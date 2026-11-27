# adb-debloat

Remove Google / manufacturer **tracking and bloat apps** from Android phones and tablets — from a Windows PC, over USB, **no root, no unlocking**.

- One command to start — it **installs ADB by itself** if it isn't on your PC (official Google download)
- **Scans** the device and shows a numbered list — pick with `1,3,5-9`, defaults are **pre-selected**
- **Report** after every run: what was removed, what failed, what was already removed, what isn't on this device
- **Background battery** restriction for heavy apps (Instagram, Facebook, Telegram, ...)
- **Restore** anything you removed, any time
- Package list built from a Motorola Edge 50 Fusion and Lenovo TB336ZU tablets (Android 16); the commands work on Android 8+

> Apps are removed with `pm uninstall -k --user 0` — they are uninstalled for your user only, never deleted from the system. A factory reset or the **Restore** option brings them back.

## Quick start

Open **PowerShell** and run:

```powershell
irm https://raw.githubusercontent.com/shatheitguy/adb-debloat/main/get.ps1 | iex
```

This downloads the tool to `%LOCALAPPDATA%\adb-debloat` and starts it. Run the same command again later to update.

**Or** download the repo (Code → Download ZIP), extract it and double-click **`debloat.cmd`**.

### On the phone first

1. **Settings → About phone →** tap **Build number** 7 times
2. **Settings → System → Developer options →** turn on **USB debugging**
3. Plug in a USB **data** cable, choose **File transfer**, then tap **Allow** on the *"Allow USB debugging?"* popup (tick *Always allow*)

## Menu

```
 [1] Scan & remove tracking / bloat apps
 [2] Restrict background battery for apps
 [3] Restore removed apps
 [4] Health check (SIM, network, battery)
 [5] Switch device
 [6] Restart device
 [0] Exit
```

In every list:

| Type | Does |
|---|---|
| `1,3,5-9` | select / unselect those numbers |
| `A` / `N` | select all / none |
| `D` | back to the defaults |
| `Enter` | go ahead with what's selected |
| `Q` | back |

Reports are saved in the `reports\` folder next to the script.

## What gets removed by default

See [`packages.csv`](packages.csv) — edit it to add your own. Pre-selected (`Preselect = Y`):

| Group | Examples |
|---|---|
| **Google tracking** | Ad Services, ad personalization, telemetry, Feedback, Location History, SafetyCore, Device Health Services |
| **Google apps** | Drive, Google TV, Assistant + "Hey Google", Meet, Photos, Google app, Gemini, Files, Kids Space, Personal Safety |
| **Motorola** | Bug2Go, crash / usage uploaders, Device Help, Gametime, Smart Connect, promo installers |
| **Lenovo** | User Experience program, promo push notifications, What's New, app-promo installers |
| **Adware & 3rd-party** | hidden Facebook services, Glance lock-screen ads, Taboola, InMobi, ironSource, Indus App Store |

**Not selected by default** (`Google optional`): Android System Intelligence, Digital Wellbeing, Chrome, YouTube, Gmail, Maps, Google Home, Android Auto, Calendar.

**Never touched:** Google Play Services, Play Store, WebView, phone / SMS / SIM / carrier components — removing those breaks banking apps, notifications and calls.

### Good to know

- Removing **Google Photos** and **Files by Google** may leave you without a gallery → install [Fossify Gallery](https://f-droid.org/packages/org.fossify.gallery/).
- Removing the **Google app** stops the home-screen search bar; the tool sets the default assistant to *none*.
- **Restart** the device once after removing apps.
- Restricting background battery for **messaging apps** delays their notifications.

## Command line

```powershell
.\debloat.ps1                          # interactive menu
.\debloat.ps1 -Action debloat          # straight to the remove list
.\debloat.ps1 -Action debloat -Auto    # remove pre-selected apps, no questions
.\debloat.ps1 -Action battery          # background battery screen
.\debloat.ps1 -Action restore          # restore screen
.\debloat.ps1 -Action health           # SIM / network / battery check
.\debloat.ps1 -DryRun                  # show what would happen, change nothing
.\debloat.ps1 -Serial ABC123           # choose a device when several are plugged in
```

## Disclaimer

Use at your own risk. Everything this tool does is reversible with **Restore** or a factory reset, but always check the list before pressing Enter.

## License

MIT
