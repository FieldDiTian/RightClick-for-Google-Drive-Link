#!/bin/zsh
set -u

PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

config_file="${GDRIVE_LINK_CONFIG:-$HOME/.config/gdrive-link-action/config}"
if [[ -r "$config_file" ]]; then
  source "$config_file"
fi

drivefs_root="${GDRIVE_DRIVEFS_ROOT:-$HOME/Library/Application Support/Google/DriveFS}"
log_file="${GDRIVE_LINK_LOG:-$HOME/Library/Logs/copy-google-drive-link.log}"
rclone_bin="${GDRIVE_RCLONE_BIN:-$(command -v rclone 2>/dev/null || true)}"
rclone_remote="${GDRIVE_RCLONE_REMOTE:-gdrive-link}"
permission_mode="${GDRIVE_LINK_PERMISSION:-anyone_reader}"
link_domain="${GDRIVE_LINK_DOMAIN:-}"

typeset -a links
typeset -a missing
typeset -a permission_failed
typeset -a items

log() {
  mkdir -p "${log_file:h}" 2>/dev/null || true
  printf '%s %s\n' "$(/bin/date '+%Y-%m-%d %H:%M:%S')" "$*" >> "$log_file"
}

sql_escape() {
  /usr/bin/python3 -c 'import sys; print(sys.argv[1].replace("'"'"'", "'"'"''"'"'"))' "$1"
}

account_dirs() {
  [[ -d "$drivefs_root" ]] || return 0
  find "$drivefs_root" -mindepth 1 -maxdepth 1 -type d -print 2>/dev/null | while IFS= read -r dir; do
    [[ -r "$dir/metadata_sqlite_db" || -r "$dir/mirror_sqlite.db" ]] && printf '%s\n' "$dir"
  done
}

make_link() {
  local path="$1"
  local id="$2"
  local mime="${3:-}"
  local is_folder="${4:-0}"
  local ext="${path##*.}"
  ext="${ext:l}"

  if [[ "$is_folder" == "1" || -d "$path" ]]; then
    printf 'https://drive.google.com/drive/folders/%s' "$id"
    return
  fi

  case "$mime:$ext" in
    application/vnd.google-apps.document:*|*:gdoc)
      printf 'https://docs.google.com/document/d/%s/edit' "$id"
      ;;
    application/vnd.google-apps.spreadsheet:*|*:gsheet)
      printf 'https://docs.google.com/spreadsheets/d/%s/edit' "$id"
      ;;
    application/vnd.google-apps.presentation:*|*:gslides)
      printf 'https://docs.google.com/presentation/d/%s/edit' "$id"
      ;;
    application/vnd.google-apps.form:*|*:gform)
      printf 'https://docs.google.com/forms/d/%s/edit' "$id"
      ;;
    application/vnd.google-apps.drawing:*|*:gdraw)
      printf 'https://docs.google.com/drawings/d/%s/edit' "$id"
      ;;
    application/vnd.google-apps.site:*|*:gsite)
      printf 'https://sites.google.com/d/%s/edit' "$id"
      ;;
    *)
      printf 'https://drive.google.com/file/d/%s/view?usp=sharing' "$id"
      ;;
  esac
}

volume_uuid_for_path() {
  local path="$1"
  local mount
  mount="$(/bin/df -P "$path" 2>/dev/null | /usr/bin/awk 'NR == 2 {print $6}')"
  [[ -z "$mount" ]] && return 1
  /usr/sbin/diskutil info -plist "$mount" 2>/dev/null | /usr/bin/plutil -extract VolumeUUID raw -o - - 2>/dev/null
}

metadata_for_cloud_id() {
  local id="$1"
  local escaped row account db
  escaped="$(sql_escape "$id")"

  account_dirs | while IFS= read -r account; do
    for db in "$account/metadata_sqlite_db" "$account/mirror_metadata_sqlite.db"; do
      [[ -r "$db" ]] || continue
      row="$(/usr/bin/sqlite3 -separator $'\t' "$db" "select i.id, i.mime_type, i.is_folder, ifnull(p.id, ''), ifnull(i.local_title, '') from items i left join stable_parents sp on sp.item_stable_id = i.stable_id left join items p on p.stable_id = sp.parent_stable_id where i.id = '$escaped' and i.trashed = 0 and i.is_tombstone = 0 limit 1;" 2>/dev/null)"
      if [[ -n "$row" ]]; then
        printf '%s' "$row"
        return 0
      fi
    done
  done
}

mirror_metadata_for_path() {
  local path="$1"
  local inode volume account mirror_db mirror_metadata_db row stable rest parent_local parent_stable name meta

  inode="$(/usr/bin/stat -f '%i' "$path" 2>/dev/null)" || return 1
  volume="$(volume_uuid_for_path "$path")" || return 1
  [[ -z "$inode" || -z "$volume" ]] && return 1

  account_dirs | while IFS= read -r account; do
    mirror_db="$account/mirror_sqlite.db"
    mirror_metadata_db="$account/mirror_metadata_sqlite.db"
    [[ -r "$mirror_db" && -r "$mirror_metadata_db" ]] || continue

    row="$(/usr/bin/sqlite3 -separator $'\t' "$mirror_db" "select stable_id, ifnull(parent_local_stable_id, ''), ifnull(local_filename, '') from mirror_item where inode = $inode and volume = '$volume' limit 1;" 2>/dev/null)"
    [[ -n "$row" ]] || continue

    stable="${row%%$'\t'*}"
    rest="${row#*$'\t'}"
    parent_local="${rest%%$'\t'*}"
    name="${rest#*$'\t'}"
    [[ -n "$stable" ]] || continue

    parent_stable=""
    if [[ -n "$parent_local" ]]; then
      parent_stable="$(/usr/bin/sqlite3 "$mirror_db" "select stable_id from mirror_item where local_stable_id = $parent_local limit 1;" 2>/dev/null)"
    fi

    meta="$(/usr/bin/sqlite3 -separator $'\t' "$mirror_metadata_db" "select i.id, i.mime_type, i.is_folder, ifnull(p.id, '') from items i left join items p on p.stable_id = ${parent_stable:-0} where i.stable_id = $stable and i.trashed = 0 and i.is_tombstone = 0 limit 1;" 2>/dev/null)"
    if [[ -n "$meta" ]]; then
      printf '%s\t%s' "$meta" "$name"
      return 0
    fi
  done
}

rclone_visible_name() {
  local name="$1"
  local mime="$2"

  case "$mime:$name" in
    application/vnd.google-apps.document:*.gdoc)
      printf '%s.docx' "${name:r}"
      ;;
    application/vnd.google-apps.spreadsheet:*.gsheet)
      printf '%s.xlsx' "${name:r}"
      ;;
    application/vnd.google-apps.presentation:*.gslides)
      printf '%s.pptx' "${name:r}"
      ;;
    application/vnd.google-apps.drawing:*.gdraw)
      printf '%s.svg' "${name:r}"
      ;;
    *)
      printf '%s' "$name"
      ;;
  esac
}

ensure_anyone_reader_via_rclone() {
  local id="$1"
  local parent_id="$2"
  local name="$3"
  local mime="$4"
  local remote_name error_file

  [[ -n "$rclone_bin" && -x "$rclone_bin" ]] || return 1
  [[ -n "$parent_id" && -n "$name" ]] || return 1

  remote_name="$(rclone_visible_name "$name" "$mime")"
  error_file="$(/usr/bin/mktemp -t gdrive-rclone-link.XXXXXX)"
  if "$rclone_bin" --drive-root-folder-id "$parent_id" link "$rclone_remote:$remote_name" >/dev/null 2>"$error_file"; then
    log "permission=ok_rclone mode=anyone_reader id=$id parent=$parent_id name=$remote_name"
    /bin/rm -f "$error_file"
    return 0
  fi

  log "permission=rclone_failed mode=anyone_reader id=$id parent=$parent_id name=$remote_name body=$(/usr/bin/tr '\n' ' ' < "$error_file" | /usr/bin/head -c 300)"
  /bin/rm -f "$error_file"
  return 1
}

drive_access_token() {
  local token

  [[ -n "$rclone_bin" && -x "$rclone_bin" ]] || return 1

  token="$("$rclone_bin" config show "$rclone_remote" 2>/dev/null | /usr/bin/python3 -c '
from datetime import datetime, timezone, timedelta
import json, sys
for line in sys.stdin:
    if line.startswith("token = "):
        token = json.loads(line.split(" = ", 1)[1])
        access_token = token.get("access_token", "")
        expiry = token.get("expiry", "")
        try:
            expires_at = datetime.fromisoformat(expiry)
            if expires_at.tzinfo is None:
                expires_at = expires_at.replace(tzinfo=timezone.utc)
        except Exception:
            expires_at = datetime.fromtimestamp(0, timezone.utc)
        if access_token and expires_at > datetime.now(expires_at.tzinfo) + timedelta(minutes=5):
            print(access_token)
        break
')"

  if [[ -z "$token" ]]; then
    "$rclone_bin" lsf "$rclone_remote:" --max-depth 1 >/dev/null 2>&1 || return 1
    token="$("$rclone_bin" config show "$rclone_remote" 2>/dev/null | /usr/bin/python3 -c '
import json, sys
for line in sys.stdin:
    if line.startswith("token = "):
        print(json.loads(line.split(" = ", 1)[1]).get("access_token", ""))
        break
')"
  fi

  [[ -n "$token" ]] || return 1
  printf '%s' "$token"
}

choose_permission_mode() {
  local choice

  choice="$(/usr/bin/osascript <<'APPLESCRIPT' 2>/dev/null
set choices to {"Anyone with link can view", "Anyone with link can comment", "Anyone with link can edit", "Domain account can view", "Domain account can comment", "Domain account can edit", "Private: copy link only"}
set picked to choose from list choices with title "Google Drive Link" with prompt "Choose sharing permission:" default items {"Anyone with link can view"}
if picked is false then
  return "cancel"
else
  return item 1 of picked
end if
APPLESCRIPT
)"

  case "$choice" in
    "Anyone with link can view")
      permission_mode="anyone_reader"
      ;;
    "Anyone with link can comment")
      permission_mode="anyone_commenter"
      ;;
    "Anyone with link can edit")
      permission_mode="anyone_writer"
      ;;
    "Domain account can view")
      permission_mode="domain_reader"
      ;;
    "Domain account can comment")
      permission_mode="domain_commenter"
      ;;
    "Domain account can edit")
      permission_mode="domain_writer"
      ;;
    "Private: copy link only")
      permission_mode="none"
      ;;
    *)
      log "permission=cancelled"
      exit 0
      ;;
  esac
}

ensure_permission() {
  local id="$1"
  local parent_id="${2:-}"
  local name="${3:-}"
  local mime="${4:-}"
  local token body http_status response

  [[ "$permission_mode" == "none" ]] && return 0

  if [[ "$permission_mode" == "anyone_reader" ]]; then
    ensure_anyone_reader_via_rclone "$id" "$parent_id" "$name" "$mime"
    return $?
  fi

  token="$(drive_access_token)"
  if [[ -z "$token" ]]; then
    log "permission=skipped reason=no_rclone_token id=$id"
    return 1
  fi

  case "$permission_mode" in
    anyone_commenter)
      body='{"type":"anyone","role":"commenter","allowFileDiscovery":false}'
      ;;
    anyone_writer)
      body='{"type":"anyone","role":"writer","allowFileDiscovery":false}'
      ;;
    domain_reader|domain_commenter|domain_writer)
      if [[ -z "$link_domain" ]]; then
        log "permission=skipped reason=no_domain mode=$permission_mode id=$id"
        return 1
      fi
      case "$permission_mode" in
        domain_reader) role="reader" ;;
        domain_commenter) role="commenter" ;;
        domain_writer) role="writer" ;;
      esac
      body="{\"type\":\"domain\",\"domain\":\"$link_domain\",\"role\":\"$role\",\"allowFileDiscovery\":false}"
      ;;
    *)
      log "permission=skipped reason=unknown_mode mode=$permission_mode id=$id"
      return 0
      ;;
  esac

  response="$(/usr/bin/mktemp -t gdrive-permission-response.XXXXXX)"
  http_status="$(/usr/bin/curl -sS -o "$response" -w '%{http_code}' \
    -X POST \
    -H "Authorization: Bearer $token" \
    -H 'Content-Type: application/json; charset=UTF-8' \
    -d "$body" \
    "https://www.googleapis.com/drive/v3/files/$id/permissions?fields=id,type&supportsAllDrives=true&sendNotificationEmail=false" 2>/dev/null)"

  if [[ "$http_status" == "200" ]]; then
    log "permission=ok mode=$permission_mode id=$id"
    /bin/rm -f "$response"
    return 0
  fi

  if /usr/bin/grep -q '"reason": "alreadyExists"' "$response" 2>/dev/null; then
    log "permission=ok_existing mode=$permission_mode id=$id status=$http_status"
    /bin/rm -f "$response"
    return 0
  fi

  log "permission=failed mode=$permission_mode id=$id status=$http_status body=$(/usr/bin/tr '\n' ' ' < "$response" | /usr/bin/head -c 300)"
  /bin/rm -f "$response"
  return 1
}

if (( $# > 0 )) && [[ -n "${1:-}" ]]; then
  items=("$@")
else
  while IFS= read -r line; do
    [[ -n "$line" ]] && items+=("$line")
  done
fi

if [[ "$permission_mode" == "ask" ]]; then
  choose_permission_mode
fi

log "run argc=$# items=${#items[@]}"

for item in "${items[@]}"; do
  id=""
  metadata=""
  rest=""
  mime=""
  is_folder=""
  parent_id=""
  name=""

  log "item=$item"
  id="$(/usr/bin/xattr -p 'com.google.drivefs.item-id#S' "$item" 2>/dev/null | /usr/bin/tr -d '\000\r\n')"

  if [[ -n "$id" ]]; then
    if [[ "$id" == local-* ]]; then
      missing+=("$item")
      log "missing=local_unsynced id=$id item=$item"
      continue
    fi

    metadata="$(metadata_for_cloud_id "$id")"
    if [[ -n "${metadata:-}" ]]; then
      id="${metadata%%$'\t'*}"
      rest="${metadata#*$'\t'}"
      mime="${rest%%$'\t'*}"
      rest="${rest#*$'\t'}"
      is_folder="${rest%%$'\t'*}"
      rest="${rest#*$'\t'}"
      parent_id="${rest%%$'\t'*}"
      name="${rest#*$'\t'}"
    else
      mime=""
      is_folder="$([[ -d "$item" ]] && printf 1 || printf 0)"
      parent_id="$(/usr/bin/xattr -p 'com.google.drivefs.item-id#S' "$(/usr/bin/dirname "$item")" 2>/dev/null | /usr/bin/tr -d '\000\r\n')"
      name="$(/usr/bin/basename "$item")"
    fi

    ensure_permission "$id" "$parent_id" "$name" "$mime" || permission_failed+=("$item")
    links+=("$(make_link "$item" "$id" "$mime" "$is_folder")")
    log "matched=xattr id=$id parent=$parent_id name=$name"
  else
    metadata="$(mirror_metadata_for_path "$item")"
    if [[ -n "${metadata:-}" ]]; then
      id="${metadata%%$'\t'*}"
      if [[ "$id" == local-* ]]; then
        missing+=("$item")
        log "missing=local_unsynced id=$id item=$item"
        continue
      fi

      rest="${metadata#*$'\t'}"
      mime="${rest%%$'\t'*}"
      rest="${rest#*$'\t'}"
      is_folder="${rest%%$'\t'*}"
      rest="${rest#*$'\t'}"
      parent_id="${rest%%$'\t'*}"
      name="${rest#*$'\t'}"

      ensure_permission "$id" "$parent_id" "$name" "$mime" || permission_failed+=("$item")
      links+=("$(make_link "$item" "$id" "$mime" "$is_folder")")
      log "matched=mirror id=$id mime=$mime is_folder=$is_folder parent=$parent_id name=$name"
    else
      missing+=("$item")
      log "missing=$item"
    fi
  fi
done

if (( ${#links[@]} == 0 )); then
  /usr/bin/osascript -e 'display alert "No Google Drive link found" message "The item may still be syncing, or it may not be managed by Google Drive for desktop."' >/dev/null 2>&1
  exit 0
fi

printf '%s\n' "${links[@]}" | /usr/bin/pbcopy

if (( ${#permission_failed[@]} > 0 )); then
  /usr/bin/osascript -e 'display notification "Link copied, but sharing permission was not changed for some items." with title "Google Drive Link"' >/dev/null 2>&1
elif (( ${#missing[@]} > 0 )); then
  /usr/bin/osascript -e 'display notification "Copied links for recognized items; some items were skipped." with title "Google Drive Link"' >/dev/null 2>&1
else
  /usr/bin/osascript -e 'display notification "Copied to clipboard." with title "Google Drive Link"' >/dev/null 2>&1
fi
