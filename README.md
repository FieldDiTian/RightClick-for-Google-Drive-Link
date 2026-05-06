# RightClick for Google Drive Link

macOS Finder Quick Actions for Google Drive for desktop.

Right-click a synced Google Drive file or folder, copy its Google Drive link, and optionally change sharing permissions without opening drive.google.com.

## GUI Preview

Finder Quick Actions:

![Finder Quick Actions menu showing Copy Google Drive Link actions](docs/images/finder-quick-actions.png)

Permission picker:

![Google Drive Link permission picker dialog](docs/images/permission-picker.png)

## Features

- Adds Finder Quick Actions:
  - `Copy Google Drive Link`
  - `Copy Google Drive Link (Choose Permission)`
- Supports files in:
  - `~/Library/CloudStorage/GoogleDrive-*`
  - Google Drive for desktop backup folders such as Desktop and Documents
- Builds links from local Google Drive for desktop metadata.
- Uses `rclone` to make the default action set `Anyone with the link can view`.
- Does not commit or ship OAuth tokens.

## Requirements

- macOS with Google Drive for desktop installed and running
- Homebrew
- rclone for permission changes

Install rclone:

```sh
brew install rclone
```

## Install

```sh
git clone git@github.com:FieldDiTian/RightClick-for-Google-Drive-Link.git
cd RightClick-for-Google-Drive-Link
./install.sh
```

When rclone opens a browser, authorize the same Google account used by Google Drive for desktop.

Then use Finder:

```text
Right-click file -> Quick Actions -> Copy Google Drive Link
```

If the actions do not appear immediately:

```text
Right-click file -> Quick Actions -> Customize...
```

Then enable the two Google Drive actions.

## Permissions

`Copy Google Drive Link`:

- copies the link
- tries to set sharing to `Anyone with the link can view`

`Copy Google Drive Link (Choose Permission)` lets you choose:

- Anyone with link can view
- Anyone with link can comment
- Anyone with link can edit
- Domain account can view
- Domain account can comment
- Domain account can edit
- Private: copy link only

For domain permissions, set your domain during install:

```sh
GDRIVE_LINK_DOMAIN=berkeley.edu ./install.sh
```

or edit:

```text
~/.config/gdrive-link-action/config
```

## Configuration

The installer writes:

```text
~/.config/gdrive-link-action/config
```

Useful settings:

```sh
GDRIVE_RCLONE_REMOTE="gdrive-link"
GDRIVE_LINK_PERMISSION="anyone_reader"
GDRIVE_LINK_DOMAIN="example.com"
```

Supported permission modes:

- `anyone_reader`
- `anyone_commenter`
- `anyone_writer`
- `domain_reader`
- `domain_commenter`
- `domain_writer`
- `none`
- `ask`

## Uninstall

```sh
./uninstall.sh
```

This removes the Quick Actions and installed script. It leaves rclone credentials in place.

## Notes

- If a file was just added, Google Drive for desktop may expose a temporary `local-*` ID. Wait for sync to finish and run the Quick Action again.
- Google Workspace admins can block public sharing or editor links. In that case, the link may be copied while the permission change fails.
- Logs are written to:

```text
~/Library/Logs/copy-google-drive-link.log
```

## Security

This project reads local Google Drive for desktop metadata to find file IDs and uses rclone/Google Drive API to change permissions when requested. It does not upload file contents.

Do not commit:

- `~/.config/rclone/rclone.conf`
- `~/.config/gdrive-link-action/config`
- logs or OAuth tokens
