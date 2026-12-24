# Scripts

One command to install an app on the platform you already have. Each app stands alone: install only the ones you want.

| App | Proxmox VE | Docker | Podman | k3s |
|---|---|---|---|---|
| [Radish](https://github.com/roobir/radish): RADIUS, TACACS+ and single sign-on | `radish-proxmox.sh` | `radish-docker.sh` | `radish-podman.sh` | `radish-k3s.sh` |

F12, labber-pve and Swimlane follow.

## Install

```sh
sudo bash -c "$(curl -fsSL https://github.com/roobir/scripts/releases/latest/download/radish-docker.sh)"
```

The installer asks a few questions, shows what it will do, and waits until the app answers. Run it again to update. On Proxmox VE, run it in the shell of the host. It shows a few menus, creates a Debian 13 container, and installs the app in it as a normal service, without Docker or Podman.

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
| `var_port`, `var_public_url` | Radish | web port, HTTPS address |
| `var_dir` | Docker | folder for the settings, `/opt/radish` |
| `var_output` | k3s | write the manifests to this file for GitOps, and leave the cluster alone |
| `var_namespace`, `var_storage_class`, `var_storage_size`, `var_address` | k3s | where it runs, its disk, and the address of the load balancer |
| `var_ctid`, `var_hostname`, `var_cores`, `var_memory`, `var_disk`, `var_storage`, `var_templates`, `var_bridge`, `var_vlan`, `var_ip`, `var_gateway` | Proxmox VE | the container |
| `var_update` | Proxmox VE | ID of a container from this installer, to update its app |
| `var_package` | Proxmox VE | a package that you made with `package.sh`; its checksum is not checked |

## What to expect

- Each file is complete: it loads no other script. It does download the app: its image from ghcr.io, or on Proxmox VE a package from this release, which holds the files of that same image. The installer knows the checksum of the package. Proxmox VE also gets the Debian template.
- The version of the app is fixed in the script. Nothing updates by itself.
- The app runs without root rights and with a read-only file system.
- On Proxmox VE, an update that does not work is undone: the version before it comes back, with its data.
- No password belongs in the command. Radish makes a code for the first administrator, and the installer shows it at the end.
- Without an HTTPS address, Radish is set up for a lab: people sign in over plain HTTP.

## Change something

The installers are Bash, because the machines they run on have no Node.js. `src/` holds the platforms and `apps/` the apps. `npm run build` puts them together in `dist/`, and `npm test` checks them (Node.js 24 and ShellCheck; no packages). `package.sh` makes the packages for Proxmox VE and needs Docker. A tag such as `v1.0.0` publishes the installers and the packages.
