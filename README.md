# Scripts

One command to install an app on the platform you already have. Each app stands alone: install only the ones you want.

| App | Proxmox VE | Docker | Podman | k3s |
|---|---|---|---|---|
| [F12](https://github.com/roobir/f12): a reverse proxy with a web application firewall | [its own](https://github.com/roobir/f12/blob/main/docs/proxmox.md) | `f12-docker.sh` | `f12-podman.sh` | `f12-k3s.sh` |
| [labber-pve](https://github.com/roobir/labber-pve): network labs on Proxmox VE | `labber-pve-proxmox.sh` | `labber-pve-docker.sh` | `labber-pve-podman.sh` | `labber-pve-k3s.sh` |
| [Radish](https://github.com/roobir/radish): RADIUS, TACACS+ and single sign-on | `radish-proxmox.sh` | `radish-docker.sh` | `radish-podman.sh` | `radish-k3s.sh` |
| [Swimlane](https://github.com/roobir/swimlane): a workboard that coding agents keep up to date | `swimlane-proxmox.sh` | `swimlane-docker.sh` | `swimlane-podman.sh` | `swimlane-k3s.sh` |

## Install

```sh
sudo bash -c "$(curl -fsSL https://github.com/roobir/scripts/releases/latest/download/radish-docker.sh)"
```

The installer asks a few questions, in windows where `whiptail` is installed (as on most Debian and Ubuntu machines) and in plain lines elsewhere. It shows what it will do, and waits until the app answers. Run it again to update. On Proxmox VE, run it in the shell of the host. It shows a few menus, creates a Debian 13 container, and installs the app in it as a normal service, without Docker or Podman.

To read it first, download the file and `SHA256SUMS` from the [latest release](https://github.com/roobir/scripts/releases/latest), then:

```sh
sha256sum --check --ignore-missing SHA256SUMS
less radish-docker.sh
sudo bash radish-docker.sh
```

## Without questions

The form on [scripts.npf.network](https://scripts.npf.network) builds such a command for you. `var_yes=1` takes the defaults. Set any other variable to change one:

```sh
sudo var_yes=1 var_public_url=https://radish.example.com bash radish-docker.sh
```

| Variable | For | Meaning |
|---|---|---|
| `var_version` | Docker, Podman, k3s | version of the app |
| `var_port`, `var_public_url` | all | web port, HTTPS address (not for F12, which serves HTTPS itself) |
| `var_menus` | Docker, Podman, k3s | `no` asks in plain lines, not in windows |
| `var_http_port`, `var_https_port` | F12 | ports for visitors, 80 and 443 |
| `var_gui_port` | labber-pve | second port, for the web pages of lab devices, 8081 |
| `var_oidc_issuer`, `var_oidc_client_id` | Swimlane | your sign-in provider (OpenID Connect) |
| `var_dir` | Docker | folder for the settings, such as `/opt/radish` |
| `var_output` | k3s | write the manifests to this file for GitOps, and leave the cluster alone |
| `var_namespace`, `var_storage_class`, `var_storage_size`, `var_address` | k3s | where it runs, its disk, and the address of the load balancer |
| `var_ctid`, `var_hostname`, `var_cores`, `var_memory`, `var_disk`, `var_storage`, `var_templates`, `var_bridge`, `var_vlan`, `var_ip`, `var_gateway` | Proxmox VE | the container |
| `var_dns`, `var_search_domain` | Proxmox VE | up to three DNS servers, and a domain or `none`, for a container with a fixed address; those of the host |
| `var_update` | Proxmox VE | ID of a container from this installer, to update its app |
| `var_package` | Proxmox VE | a package that you made with `package.sh`; its checksum is not checked |

## What to expect

- Each file is complete: it loads no other script. It does download the app: its image from ghcr.io, or on Proxmox VE a package from this release, which holds the files of that same image. The installer knows the checksum of the package. Proxmox VE also gets the Debian template.
- The version of the app is fixed in the script. Nothing updates by itself.
- The app runs without root rights and with a read-only file system.
- On Proxmox VE, an update that does not work is undone: the version before it comes back, with its data.
- No password belongs in the command. F12 and Radish make a code for the first administrator, and the installer shows it at the end. For labber-pve and Swimlane, the installer makes the password of the administrator, shows it once, and keeps only its hash.
- Without an HTTPS address, the other apps are set up for a lab: people sign in over plain HTTP. F12 always has HTTPS.

## F12: ports and Proxmox VE

- F12 wants ports 80 and 443 of the machine, for visitors. If another proxy has them, set `var_http_port` and `var_https_port`.
- On a fresh k3s, Traefik has both. The installer then suggests 8880 and 8443. To give F12 the usual ports, start k3s with `--disable traefik`, or set `var_address` to a free address of MetalLB or kube-vip.
- Port 8181 has the administration pages. Do not forward it from the internet.
- On Proxmox VE, use [the installer of F12](https://github.com/roobir/f12/blob/main/docs/proxmox.md). It checks the signature of the package, and can also make a pair that shares one address.
- F12 can update itself from its own pages. An update with this installer works too; the newest version runs.

## labber-pve: after the install

- Sign in as `admin`, then open Settings, Connection and run the setup wizard. It connects labber-pve to your Proxmox VE, with an account of its own. The machine must reach the Proxmox VE API on port 8006.
- Change the password in labber-pve. It is stored with the data, so a new installation on old data keeps the old accounts.
- The disk must hold the largest appliance image that you upload, because it lands there on its way to Proxmox VE.
- Radish uses port 8081 too. On one machine with Docker or Podman, set `var_port` and `var_gui_port` for labber-pve.

## Swimlane: sign-in

- With a sign-in provider, everybody in your team can sign in. Allow the redirect address that the installer shows. The installer asks for the client secret without showing it; do not put it in a command.
- Without a provider, only the administrator can sign in, which is enough to try it.
- Without HTTPS, Swimlane works at one address only. When that changes, for example with DHCP, change `PUBLIC_URL` in `swimlane.env` and restart it. On k3s, run the installer again.
- On k3s, the secrets are in the Secret `swimlane-secrets`, and an update leaves them alone. With `var_output`, you make that Secret yourself.
- To set another password, follow [the guide of Swimlane](https://github.com/roobir/swimlane/blob/main/docs/INSTALL.md#break-glass-administrator-optional) and replace `ADMIN_PASSWORD_HASH`. With Docker, keep the single quotes around it.

## Change something

The installers are Bash, because the machines they run on have no Node.js. `src/` holds the platforms and `apps/` the apps. `test/APP.old` is the version that the update test starts from. `npm run build` puts them together in `dist/`, and `npm test` checks them (Node.js 24 and ShellCheck; no packages). `package.sh` makes the packages for Proxmox VE and needs Docker. A tag such as `v1.0.0` publishes the installers and the packages.
