# Installing on the iPad (Windows, no Mac)

The app is sideloaded: GitHub builds an IPA, and **Impactor** on Windows signs it with your Apple ID
and installs it over USB. That's the same tool you use for Henge
(`C:\Users\ashme\henge-install\Impactor-windows-x86_64-portable.exe`).

## One-time setup
1. **Developer Mode on the iPad** (only if it isn't on yet): Settings → Privacy & Security → Developer Mode → On, then restart.
   It's already on if Henge runs.
2. **Apple Devices app** on Windows (Microsoft Store) lets Windows see the iPad over USB.
   Also used to copy the app's log files off the iPad.

## Get the IPA
Each green CI run on `main` uploads an artifact named **RemotePlay-ipa**:
- Web: repo → Actions → latest green "Build" run → Artifacts → RemotePlay-ipa (zip with the IPA + SHA-256).
- Or in Git Bash: `gh run download -R Ashmeet-21/remoteplay-ios -n RemotePlay-ipa -D ~/Downloads/RemotePlay`

Optional check: `sha256sum RemotePlay.ipa` must match `RemotePlay.ipa.sha256`.

## Install
1. Connect the iPad with a USB cable, unlock it, and tap **Trust** if asked.
2. Run `Impactor-windows-x86_64-portable.exe`.
3. Sign in with your Apple ID if asked. A free Apple ID works.
4. Drag `RemotePlay.ipa` into Impactor (or use its open/import button) and choose **Install**.
5. On the iPad, the first time only: Settings → General → VPN & Device Management → your Apple ID → **Trust**.
6. Open **Remote Play**.

### Free Apple ID limits
- The signature lasts **7 days**. After that the app won't open: install the IPA again with Impactor. Your sign-in and settings stay.
- At most 3 sideloaded apps at once (Henge counts as one).

## First connection test (PS5 in India)
1. The PS5 must be in **rest mode** with Remote Play enabled:
   PS5 Settings → System → Remote Play → Enable Remote Play, and
   Settings → System → Power Saving → Features Available in Rest Mode → Stay Connected to the Internet + Enable Turning On PS5 from Network.
2. In the app: **Sign in to PSN** with the account that owns the PS5. The console list should show the PS5.
3. Stream settings → preset **Long distance (720p60, 8 Mbps)** for the first try.
4. Tap the PS5. Expected steps on screen: "Asking PSN…" → "Opening a direct connection…" → "Starting the stream…" → video.
5. Connect a controller to the iPad over Bluetooth (DualSense: hold PS + Create until the light blinks).
6. Triple-tap the screen to show or hide the stats overlay.

## Sending me a log
Logs never contain your PSN tokens or console keys (they're masked before anything is written).
- On the iPad: console list → log icon (top right) → Share. Or:
- On Windows: Apple Devices → your iPad → Files → Remote Play → `Logs` → drag the newest `.log` to the Desktop.
Then tell me where it is (for example `Desktop\remoteplay.log`).
