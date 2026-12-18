# shater-emulator

Public repo used only to run an Android emulator on GitHub-hosted runners and take
screenshots of the Shater APKs. Public repos get free Actions minutes.

No secrets, no app source, no user data. The APK is downloaded from the official
download server at run time.

## Run it

Actions -> emulator-screens -> Run workflow. Optional inputs:

- `apk_url` - direct APK URL (default: the parent app from the official download page)
- `api_level` - emulator API level (default 30)

Screenshots and logs land in the `screens` artifact of the run.
