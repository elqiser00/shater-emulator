# shater-emulator

Public repo that runs an Android emulator on GitHub-hosted runners and takes
screenshots of the Shater parent app (`com.shater.parent`).

Public repos get free Actions minutes, so runs here cost nothing and do not
touch the account's private-repo minute budget.

No secrets, no app source, no user data. The APK is downloaded at run time.

## Run it

Actions -> **emulator-screens** -> *Run workflow*:

| input | default | meaning |
|---|---|---|
| `apk_url` | the vc261 release asset in this repo | direct APK URL |
| `api_level` | `30` | emulator API level |

Everything lands in the run's **screens** artifact: PNG frames + `logs/`
(UI-tree dumps, the text of every node, `dumpsys package ... camera`,
install log, logcat).

## How the script drives the app

`scripts/capture.sh` installs the APK without granting runtime permissions,
sets a phone-sized screen, then walks the app:

1. language screen -> العربية
2. permissions explainer -> متابعة
3. denies the system permission dialogs
4. login -> "سجّل دلوقتي" -> registration screen (frame: card number field)
5. starts `NidActivity` as root (`exported=false`) -> national-ID card screen
6. taps "صوّر البطاقة" -> camera permission dialog -> DENY
7. grants CAMERA and taps again -> camera app open

Every step writes `out/<step>.png` and `out/logs/texts-<step>.txt`, and the
script prints `OK:`/`FAIL:` per check so the log says which step broke.

### Known limit

`NidActivity` renders without a session, but the app redirects to
`LoginActivity` on the first interaction when no parent is logged in. The
camera-open and permission-denied frames therefore need a logged-in parent
account. Add it as repo secrets and export them in the emulator step, e.g.

```yaml
- name: Log in as the CI parent
  if: ${{ secrets.SHATER_CI_PARENT_USER != '' }}
  run: bash scripts/login.sh "${{ secrets.SHATER_CI_PARENT_USER }}" "${{ secrets.SHATER_CI_PARENT_PASS }}"
```

`scripts/login.sh` is not written yet; it should type the credentials into the
login screen with `adb shell input text` and never echo them.
