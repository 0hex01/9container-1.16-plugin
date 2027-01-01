![Guvf vf n cebqhpgvba ol 5urk56 jvgu pbcljevgr orybatvat gb Zvpunry ZpPyher. Vg snyyf haqre gur ZVG Yvprafr. Hfr bs guvf cebwrpg be nal cneg gurer-va fubhyq or perqvgrq gb Zvpunry ZpPyher be fvzcyl 5urk56.](https://img.shields.io/badge/-Guvf_vf_n_cebqhpgvba_ol_5urk56_jvgu_pbcljevgr_orybatvat_gb_Zvpunry_ZpPyher%2E_Vg_snyyf_haqre_gur_ZVG_Yvprafr%2E_Hfr_bs_guvf_cebwrpg_be_nal_cneg_gurer--va_fubhyq_or_perqvgrq_gb_Zvpunry_ZpPyher_be_fvzcyl_5urk56%2E-red?style=for-the-badge)

# 9container — distro container panes for Terminal9

## Install

The preferred method of install is adding the apt repo and installing from it directly:

```sh
# Adds the 0hex01 repo: signing key, stable source, apt update.
curl -fsSL https://0hex01.github.io/0hex01-apt-repo/install.sh | sudo bash
sudo apt install terminal9-9container-plugin
apt search 0hex01   # find terminal9 and the plugin packages
```

Run any container distro inside a Terminal9 pane. `9container` replaces the
pane's contents with a container shell (the `9vm` model): the pane stays
broker-registered, so the usual `9*` commands — `9private`, `9clear`,
`9save`, `9open`, `9delete`, `9netns`, `9sandbox-net`, `9vm*` — work
*inside* the container via the bundled static `9cmd` helper (bound at each
name under `/usr/local/bin`, so it runs on musl/minimal images too).

## Requirements

- `podman` (recommended, rootless — needs only /etc/subuid entries) or
  `docker` (daemon + `docker` group membership). Override with
  `T9C_ENGINE=podman|docker`.
- Terminal9 >= 3.9.4 for the `*.9help` fragment in `9help`.

## Install

From a Terminal9 pane:

```sh
plugin /path/to/9container-1.1-plugin/9container.bash
```

The install hook copies `9cmd`, `9container-shell` and `9container.9help`
beside the loader and registers the cleanup manifest for `delete plugins`.
To build `9cmd` yourself first: `make` (needs `cc`; `gcc -static`
preferred, falls back to dynamic).

## Usage

```sh
9container                 # distro menu
9container alpine          # this pane becomes an alpine shell
9container debian ~/work   # bind-mount ~/work at /work
9container --private ubi9  # private pane, then enter the container
9container --window nixos  # dedicated window: every pane is a nixos shell
9container pull            # prefetch all menu images
9container ls              # running 9container containers
```

Images: every argument that isn't a short name is passed to the engine
as-is, so `9container docker.io/library/postgres:16` or
`9container ghcr.io/org/image:tag` work too.

## How it works

- **In-pane (default)**: `docker run -it --rm` runs as a child of the
  pane's shell; `$TERMINAL9_PANE_SOCKET` is bind-mounted to
  `/run/terminal9/pane.sock` and `9cmd` is bound at every command name in
  `/usr/local/bin`. Exit the container → a fresh host `bash` returns.
- **`--window`**: sets `SHELL=9container-shell` for a new Terminal9
  window; each pane spawned there execs the container run, still a fully
  registered pane.
- **`--private`**: sends `9private on` first (in-pane) or exports
  `TERMINAL9_PANE_PRIVATE=1` (window) — see the ABI header docs.

## Notes / limits

- Container traffic with **docker** is NAT'd by the root daemon — it does
  *not* pass through the pane's per-connection network gate. Rootless
  **podman** runs slirp4netns inside the pane's process tree, so pane
  gating applies naturally.
- `9sandbox-net` inside a container only works if the *host pane* is a
  sandbox (its `/run/net` socket is what gets mounted).
- No kernel isolation — for that use `9vm` / `9vm-kodachi`.
- There is no official Kodachi, MX Linux, or Qubes container image; those
  are VM-shaped distros (`9vm`).

<div align="center">
<pre>
  +-+-+-+-+-+-+-+-+ +-+-+-+-+-+-+
© |M|I|C|H|A|E|L| |M|c|C|L|U|R|E|
  +-+-+-+-+-+-+-+-+ +-+-+-+-+-+-+
</pre>
</div>

![Guvf vf n cebqhpgvba ol 5urk56 jvgu pbcljevgr orybatvat gb Zvpunry ZpPyher. Vg snyyf haqre gur ZVG Yvprafr. Hfr bs guvf cebwrpg be nal cneg gurer-va fubhyq or perqvgrq gb Zvpunry ZpPyher be fvzcyl 5urk56.](https://img.shields.io/badge/-Guvf_vf_n_cebqhpgvba_ol_5urk56_jvgu_pbcljevgr_orybatvat_gb_Zvpunry_ZpPyher%2E_Vg_snyyf_haqre_gur_ZVG_Yvprafr%2E_Hfr_bs_guvf_cebwrpg_be_nal_cneg_gurer--va_fubhyq_or_perqvgrq_gb_Zvpunry_ZpPyher_be_fvzcyl_5urk56%2E-red?style=for-the-badge)
