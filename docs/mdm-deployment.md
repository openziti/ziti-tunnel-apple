# Deploying with Device Management

How to deploy Ziti Desktop Edge (macOS) and Ziti Mobile Edge (iOS) to managed devices with an MDM, and check that it worked. The reference docs have the details:

- [configuration-profiles.md](configuration-profiles.md): the tunnel configuration (VPN payload) and its settings
- [managed-app-config.md](managed-app-config.md): networks to join, and turning off adding or removing identities
- [allowed-networks.md](allowed-networks.md): keeping devices on your own networks

## What to deploy

| Piece | Example | Needed |
|-------|---------|--------|
| The app | App Store, through Apps and Books | Yes |
| Tunnel configuration profile | [`ziti-macos.mobileconfig`](examples/ziti-macos.mobileconfig), [`ziti-ios.mobileconfig`](examples/ziti-ios.mobileconfig) | Recommended: lets you lock the settings, and set `allowedCAs` and `interceptOnly` |
| App configuration | [`ziti-macos-appconfig.mobileconfig`](examples/ziti-macos-appconfig.mobileconfig) or [the Jamf schema](examples/ziti-macos-appconfig.schema.json), [`ziti-ios-appconfig.plist`](examples/ziti-ios-appconfig.plist) | To add your networks for users, and restrict identities |
| Notifications | [`ziti-macos-notifications.mobileconfig`](examples/ziti-macos-notifications.mobileconfig), [`ziti-ios-notifications.mobileconfig`](examples/ziti-ios-notifications.mobileconfig) | Recommended: sign-in and MFA prompts arrive as notifications |
| Inventory script (macOS) | [`jamf-ea-ziti-status.sh`](examples/jamf-ea-ziti-status.sh) | Optional |

Deploy the app first. The tunnel configuration profile names the app's network extension, and the app configuration is for an installed app (on iOS, one the MDM manages).

## 1. The app

Buy the app through Apple Business Manager or Apple School Manager (Apps and Books) and assign it to devices, so it installs without an Apple Account:

- [Ziti Desktop Edge](https://apps.apple.com/app/ziti-desktop-edge/id1460484572) (macOS, `io.netfoundry.ZitiPacketTunnel`)
- [Ziti Mobile Edge](https://apps.apple.com/us/app/ziti-mobile-edge/id1460484353) (iOS, `io.netfoundry.ZitiMobilePacketTunnel`)

On iOS, the app has to be managed by the MDM for the app configuration to reach it. If a user installed it before, have the MDM take over management of it. On supervised devices, consider making the app non-removable: deleting it deletes its identities.

## 2. Tunnel configuration profile

Edit an example from [configuration-profiles.md](configuration-profiles.md) and deliver it as a custom profile. For macOS, fill in `ProviderDesignatedRequirement` from the installed app first.

Set `locked` to keep users from changing the tunnel settings. A locked profile can also:

- restrict identities to your networks with `allowedCAs` ([allowed-networks.md](allowed-networks.md));
- keep devices from hosting services with `interceptOnly`.

A locked profile that sets `allowedCAs` or `interceptOnly` takes over right away, briefly disconnecting a connected tunnel. On iOS, installing it turns the connected tunnel off, and the tunnel connects on the locked configuration when it's next turned on. Other locked profiles take over the next time the tunnel disconnects. See [Locked configurations](configuration-profiles.md#locked-configurations).

## 3. App configuration

Use the keys in [managed-app-config.md](managed-app-config.md):

- **iOS:** the MDM's app configuration for Ziti Mobile Edge. MDMs that take XML accept the contents of [`ziti-ios-appconfig.plist`](examples/ziti-ios-appconfig.plist).
- **macOS:** managed preferences for `io.netfoundry.ZitiPacketTunnel`. Upload [`ziti-macos-appconfig.mobileconfig`](examples/ziti-macos-appconfig.mobileconfig), or build the payload from a form with [the JSON schema](examples/ziti-macos-appconfig.schema.json) where the MDM takes one (Jamf Pro, below).

The app adds an identity for each network in `networks`, waiting to enroll. Users enroll with Enroll, signing in with your identity provider. Setting `provider` and `type` skips those choices.

## 4. Notifications

The app asks for permission to show notifications when it first starts. It uses them for sign-in and MFA prompts, for an identity blocked by your organization, and for errors that need the user. If notifications are off, users miss those prompts, and identities stop working until they open the app.

The notifications payloads in [`ziti-macos-notifications.mobileconfig`](examples/ziti-macos-notifications.mobileconfig) and [`ziti-ios-notifications.mobileconfig`](examples/ziti-ios-notifications.mobileconfig) turn them on, with banners that stay on screen on macOS (`AlertType` `2`) and temporary banners on iOS (`1`). Replace their `PayloadIdentifier` and `PayloadUUID` values with your own before deploying.

On iOS the payload needs a supervised device, and a device takes only one: if you already deploy notification settings, add the Ziti Mobile Edge entry to that payload instead. Devices enrolled with User Enrollment don't accept the payload.

## 5. Checking devices

### The status report

The app keeps a status report for device inventory (2.61 or later). It writes it when it starts, once the tunnel configuration has loaded, and whenever something in it changes while the app runs. So the report describes the app's last run: a device where the app hasn't run for a while reports old values, with `updated` saying when.

- **macOS:** `~/Library/Group Containers/<team>.ZitiPacketTunnel.group/status.plist`. Each user on a Mac has their own. The [extension attribute](examples/jamf-ea-ziti-status.sh) reads the one for the user logged in at the screen, along with the connection status from the system, which is current even when the app isn't running. The file is the user's: they can change or delete it, so use it to spot problems, not as proof of compliance.
- **iOS:** managed app feedback (`com.apple.feedback.managed`), which MDMs that support it collect from the app with the `ManagedApplicationFeedback` command. An MDM that reads it with `DeleteFeedback` clears it until something in it changes.

| Key | Type | Notes |
|-----|------|-------|
| `version` | string | App version and build |
| `tunnelStatus` | string | `Connected`, `Connecting`, `Disconnecting`, `Disconnected`, `Reasserting` (including while the app restarts the tunnel) or `Invalid`, as the app last saw it |
| `tunnelSettings` | string | The tunnel configuration in use: `locked`, `editable`, `none`, or `invalid` (a locked one the tunnel can't start on, used because there's no other) |
| `lockedPending` | boolean | A locked configuration is waiting to take over from the one in use |
| `interceptOnly` | boolean | Of the configuration in use |
| `allowedCAsIgnored` | boolean | Only when true: the configuration in use sets `allowedCAs` but isn't locked, so the app ignores them |
| `allowedCACount` | integer | With allowed CAs in effect (from a locked configuration, including one waiting to take over): how many CAs are allowed |
| `identities`, `identitiesEnrolled`, `identitiesEnabled` | integer | All identities, including ones users added themselves |
| `identitiesBlocked` | integer | With allowed CAs in effect: enrolled identities that aren't allowed |
| `managedNetworks` | integer | With an app configuration: the valid `networks` entries |
| `disableAddIdentity`, `disableRemoveIdentity` | boolean | With an app configuration: its restrictions |
| `managedIdentities` | array | With an app configuration: an entry for each identity on your `networks`, with `controller` (the network's, as configured), `enrolled`, `enabled` and `blocked` |
| `updated` | date | When the app last wrote the report |

The report has no identity names. Identities on other networks, which users added themselves, are only counted.

### On the device

- **macOS:** `scutil --nc list` shows the tunnel configuration and its status. `profiles list` shows the installed profiles. The app's Snapshot shows its settings, managed configuration and identities.
- **iOS:** Settings > General > VPN & Device Management shows the profiles. The app's support email includes the same summary as the macOS snapshot.

## 6. Removing

- Removing the tunnel configuration profile disconnects the tunnel. The app creates its own configuration again, and lifts what a locked profile set (`allowedCAs`, `interceptOnly`).
- Removing the app configuration lifts its restrictions. Identities stay, including the ones added for `networks`.
- On iOS, removing the app removes its identities. On macOS, its identities and status report stay in the user's Library (`~/Library/Group Containers/<team>.ZitiPacketTunnel.group`) until the user removes them, e.g., in the app if it's installed again.

## Jamf Pro

| Piece | Where |
|-------|-------|
| macOS app | Mac Apps > App Store apps or apps purchased in volume. Distribution Method: Install Automatically |
| iOS app | Mobile Device Apps. Turn on managing the app if users may have installed it themselves |
| Tunnel configuration profile | Configuration Profiles (Computers or Mobile Devices) > Upload, with the edited example |
| macOS app configuration | Computers > Configuration Profiles > Application & Custom Settings > External Applications > Add. Source: Custom Schema, Preference Domain `io.netfoundry.ZitiPacketTunnel`, schema from [`ziti-macos-appconfig.schema.json`](examples/ziti-macos-appconfig.schema.json). Or upload the example profile |
| iOS app configuration | Mobile Device Apps > Ziti Mobile Edge > App Configuration, with the contents of [`ziti-ios-appconfig.plist`](examples/ziti-ios-appconfig.plist) |
| Notifications | Configuration Profiles > Notifications, or upload the example profiles |
| Extension attribute | Settings > Computer Management > Extension Attributes > New. Input Type: Script, with [`jamf-ea-ziti-status.sh`](examples/jamf-ea-ziti-status.sh). Data Type: String |

The extension attribute reads the app's container, which macOS can protect from other apps. If it reports `no status report` on a Mac where the app has run, give the Jamf agent (`/usr/local/jamf/bin/jamf`) Full Disk Access with a Privacy Preferences Policy Control payload.

To report a single value for a smart group (e.g., Macs with blocked identities), copy the script, set `FIELD` to a report key such as `identitiesBlocked`, and add it as another attribute.

## Other MDMs

The same pieces work with any MDM that can deliver custom configuration profiles and managed app configuration. What differs is where each goes: look for "custom profile" or "custom settings" for the profiles, "application preferences" or "managed preferences" for the macOS app configuration, and "app configuration" for iOS. Inventory scripts like the extension attribute go wherever the MDM runs custom inventory scripts on Macs.
