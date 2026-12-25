# Security policy

**Report a vulnerability privately**, not in a public issue: choose **Security > Report a vulnerability** on GitHub. Include the
name of the installer, the version of the app and the steps. Expect a first answer within a week.

Only the latest release gets fixes. For a problem in an app itself, report it to that app:
[F12](https://github.com/roobir/f12/security), [labber-pve](https://github.com/roobir/labber-pve/security),
[Radish](https://github.com/roobir/radish/security) or [Swimlane](https://github.com/roobir/swimlane/security).

## Please report

- An installer that runs or downloads something else than it says
- A password or key that ends up in a log, a command line or a file that others can read
- An app that gets more rights than it needs

## What to know before you run one

- Most installers need root, because they add a service. Read the file first: it is complete and loads no other script
- `SHA256SUMS` in each release shows that a download is undamaged. It comes from the same place as the installers, so it does
  not protect against somebody who can change the release itself
- Installers name a fixed version of the app. They do not pin the digest of its image
- F12 on Proxmox VE has its own installer, which checks a signature
