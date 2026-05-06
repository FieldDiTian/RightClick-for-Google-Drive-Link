#!/bin/zsh
set -euo pipefail

rm -rf "$HOME/Library/Scripts/gdrive-link-action"
rm -rf "$HOME/Library/Services/Copy Google Drive Link.workflow"
rm -rf "$HOME/Library/Services/Copy Google Drive Link (Choose Permission).workflow"

/System/Library/CoreServices/pbs -flush 2>/dev/null || true

cat <<'EOF'
Uninstalled Quick Actions and script files.

The rclone remote and config file were left in place:
  ~/.config/rclone/rclone.conf
  ~/.config/gdrive-link-action/config
EOF
