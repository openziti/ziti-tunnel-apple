# Ziti Packet Tunnelers for macOS and iOS 
Apple Network Extension (PacketTunnelProvider) for routing traffic over an [OpenZiti](https://docs.openziti.io/docs/learn/introduction/) network.

Released versions are vailable from the respective Apple App Stores:
- [Ziti Desktop Edge for macOS](https://apps.apple.com/app/ziti-desktop-edge/id1460484572)
- [Ziti Mobile Edge for iOS](https://apps.apple.com/us/app/ziti-mobile-edge/id1460484353)

## Required `xcconfig` Settings
Create a file called `Configs/workspace-settings-overrides.xcconfig` and populate with appropriate values. 
```
DEVELOPMENT_TEAM = XXXXXXXXXX

PRIVACY_POLICY_URL = http:/$()/...
TERMS_URL = http:/$()/...
SUPPORT_EMAIL = help@...

MAC_APP_IDENTIFIER = ...
MAC_EXT_IDENTIFIER = ....ptp

IOS_APP_IDENTIFIER = ...mobile
IOS_EXT_IDENTIFIER = ...mobile.ptp
IOS_SHARE_IDENTIFIER = ...mobile.share
```

## Configuration Profiles
The tunnel configuration can be installed with a configuration profile. See [docs/configuration-profiles.md](docs/configuration-profiles.md).

An organization's device management can also add networks to the app and restrict adding or removing identities. See [docs/managed-app-config.md](docs/managed-app-config.md). To keep devices on the organization's own networks, see [docs/allowed-networks.md](docs/allowed-networks.md).

For a walkthrough of deploying with an MDM, Jamf Pro included, and checking devices afterwards, see [docs/mdm-deployment.md](docs/mdm-deployment.md).

## Getting Help
Please use these community resources for getting help.
- Read the [docs](https://docs.openziti.io/docs/learn/introduction/)
- Participate in discussion on [Discourse](https://openziti.discourse.group/)
- Use GitHub [issues](https://github.com/openziti/ziti-tunnel-apple/issues) for tracking bugs and feature requests.
