# Troubleshooting

## Quick Action is missing

Open Finder, right-click a file, choose:

```text
Quick Actions -> Customize...
```

Enable:

- `Copy Google Drive Link`
- `Copy Google Drive Link (Choose Permission)`

You can also rerun:

```sh
./install.sh
```

## Link is still private

Check that rclone is installed and authorized:

```sh
rclone about gdrive-link:
```

If your remote has a different name, edit:

```text
~/.config/gdrive-link-action/config
```

and set:

```sh
GDRIVE_RCLONE_REMOTE="your-remote-name"
```

## File reports as unsynced

Google Drive for desktop may temporarily assign a local ID before upload finishes. Wait until sync completes and retry.

## Domain sharing does not work

Set a domain:

```sh
GDRIVE_LINK_DOMAIN=example.com ./install.sh
```

Some Workspace admins disable domain or public sharing. In that case the script cannot override the policy.

## Logs

Open:

```text
~/Library/Logs/copy-google-drive-link.log
```
