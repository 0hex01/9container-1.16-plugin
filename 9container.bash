# terminal9-reload-on-install
# Terminal9 9container 1.2 — distro container panes via podman/docker.
_9container_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P) || return 1

# short-name=registry/image:tag — every genuinely independent distro lineage
# with a published base image, plus the two practical derivatives.
_9container_images=(
    "alpine=docker.io/library/alpine"
    "debian=docker.io/library/debian:trixie"
    "ubuntu=docker.io/library/ubuntu:24.04"
    "archlinux=docker.io/library/archlinux"
    "void=docker.io/voidlinux/voidlinux"
    "void-musl=docker.io/voidlinux/voidlinux-musl"
    "gentoo=docker.io/gentoo/stage3"
    "nixos=docker.io/nixos/nix"
    "clearlinux=docker.io/library/clearlinux"
    "fedora=docker.io/library/fedora"
    "opensuse=docker.io/opensuse/leap"
    "tumbleweed=docker.io/opensuse/tumbleweed"
    "mageia=docker.io/library/mageia"
    "openmandriva=docker.io/openmandriva/cooker"
    "photon=docker.io/library/photon"
    "chimera=docker.io/chimeralinux/chimera"
    "rhel9=docker.io/redhat/ubi9"
    "wolfi=cgr.dev/chainguard/wolfi-base"
    "slackware=docker.io/aclemons/slackware"   # community image (Slackware ARM maintainer)
    "kali=docker.io/kalilinux/kali-rolling"            # offensive-security toolset
    "parrot=docker.io/parrotsec/parrot"                # security + privacy toolset
    "blackarch=docker.io/blackarchlinux/blackarch"     # Arch-based pentest repos
    "rocky=docker.io/library/rockylinux"               # RHEL-compatible
    "almalinux=docker.io/library/almalinux"            # RHEL-compatible
    "centos=quay.io/centos/centos:stream9"             # RHEL upstream stream
    "amazonlinux=docker.io/library/amazonlinux"        # AWS Linux
    "devuan=docker.io/devuan/devuan"                   # Debian without systemd
    "artix=docker.io/artixlinux/artixlinux"            # Arch without systemd
    "busybox=docker.io/library/busybox"                # minimal userland
    "deepin=docker.io/linuxdeepin/deepin"              # deepin Linux userland
    "salix=docker.io/salixos/salix64"                  # Salix (Slackware-derived, official)
    "slitaz=docker.io/slitaz/slitaz-base"              # SliTaz — tiny rolling distro (official)
    "cachyos=docker.io/cachyos/cachyos"                # optimized Arch (generic x86-64)
    "cachyos-v3=docker.io/cachyos/cachyos-v3"          # optimized Arch (x86-64-v3, needs AVX2)
    "manjaro=docker.io/manjarolinux/base"              # Manjaro base (official org)
    "tinycore=docker.io/tatsushid/tinycore"            # Tiny Core Linux (de-facto image)
    "openkylin=docker.io/openkylin/openkylin"          # openKylin (official)
    "anduinos=docker.io/aiursoft/anduinos"             # AnduinOS (official org)
    "ultramarine=ghcr.io/ultramarine-linux/ultramarine" # Fedora-atomic family (official GHCR)
    "vanilla=ghcr.io/vanilla-os/pico"                  # Vanilla OS base (official GHCR)
    "pwsh=mcr.microsoft.com/powershell:lts-debian-12"   # Microsoft PowerShell on Debian 12
)

# Commands mounted inside each container — the static 9cmd binary is bound
# at each of these names so the usual pane commands reach the host pane.
_9container_commands=(9private 9clear 9sandbox 9vm 9vm-gui 9vmopen 9vmdelete
    9vmpause 9pause vmpause 9vm-pause 9netns 9sandbox-net 9save 9open 9delete
    9container)

_9container_engine() {
    if [[ -n ${T9C_ENGINE-} ]]; then
        command -v -- "$T9C_ENGINE" 2>/dev/null && return
    fi
    command -v podman 2>/dev/null || command -v docker 2>/dev/null
}

# Resolve a short name to a fully-qualified image; pass through anything
# that already looks like registry/name or name:tag.
_9container_resolve() {
    local arg=$1 entry
    [[ $arg == ubi9 || $arg == rhel ]] && arg=rhel9  # old name + bare rhel
    for entry in "${_9container_images[@]}"; do
        [[ ${entry%%=*} == "$arg" ]] && { printf '%s' "${entry#*=}"; return 0; }
    done
    case $arg in
        */*|*:*) printf '%s' "$arg" ;;        # already qualified or tagged
        *)      printf 'docker.io/library/%s' "$arg" ;;
    esac
}

# Assemble the run argv into _9container_run[]: $1=image $2=workdir-or-empty
_9container_run_args() {
    local engine image=$1 workdir=$2 scratch=${3:-0} name=${4:-${image##*/}} cmd
    engine=$(_9container_engine) || {
        printf '9container: podman or docker is required — run 9container install.\n' >&2
        return 1
    }
    local cname="t9c-$$-$RANDOM"
    _9container_run=("$engine" run -it --rm
        --name "$cname"
        --hostname "t9-$name"
        -e "TERM=${TERM:-xterm-256color}"
        -e "T9C_CONTAINER=$cname")
    if [[ -S ${TERMINAL9_PANE_SOCKET-} ]]; then
        _9container_run+=(
            -v "$TERMINAL9_PANE_SOCKET:/run/terminal9/pane.sock"
            -e "TERMINAL9_PANE_SOCKET=/run/terminal9/pane.sock")
        if [[ -f $_9container_dir/9cmd ]]; then
            for name in "${_9container_commands[@]}"; do
                _9container_run+=(-v "$_9container_dir/9cmd:/usr/local/bin/$name:ro")
            done
        fi
        [[ -S /run/net ]] &&
            _9container_run+=(-v "/run/net:/run/net")
    fi
    # Host engine socket — the in-container 9container commands (9cmd at
    # /usr/local/bin/9container) talk the docker-compat API on it. podman's
    # user socket is socket-activated; start the unit if it's absent.
    local esock=
    case ${engine##*/} in
        podman)
            esock=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/podman/podman.sock
            [[ -S $esock ]] || systemctl --user start podman.socket 2>/dev/null ;;
        docker)
            for esock in "${XDG_RUNTIME_DIR-}/docker.sock" /var/run/docker.sock; do
                [[ -S $esock ]] && break; esock=
            done ;;
    esac
    if [[ -S ${esock-} ]]; then
        _9container_run+=(-v "$esock:/run/9c-engine.sock"
            -e "T9C_ENGINE_SOCK=/run/9c-engine.sock")
        local registry=$(_9container_saved_dir)
        mkdir -p -- "$registry" &&
            _9container_run+=(-v "$registry:$registry"
                -e "T9C_SAVED_DIR=$registry")
    fi
    # GUI forwarding — X11 socket + cookie, Wayland socket if present.
    # All best-effort: headless hosts simply get no display mounts.
    if [[ -n ${DISPLAY-} && -d /tmp/.X11-unix ]]; then
        _9container_run+=(-v /tmp/.X11-unix:/tmp/.X11-unix -e "DISPLAY=$DISPLAY")
        local xauth=${XAUTHORITY:-$HOME/.Xauthority}   # often unset, file exists
        [[ -f $xauth ]] &&
            _9container_run+=(-v "$xauth:/root/.Xauthority:ro"
                -e XAUTHORITY=/root/.Xauthority)
    fi
    if [[ -n ${WAYLAND_DISPLAY-} && -S ${XDG_RUNTIME_DIR-}/$WAYLAND_DISPLAY ]]; then
        _9container_run+=(-v "$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY:$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY"
            -e "WAYLAND_DISPLAY=$WAYLAND_DISPLAY" -e "XDG_RUNTIME_DIR=$XDG_RUNTIME_DIR")
    fi
    if [[ -n $workdir ]]; then
        [[ -d $workdir ]] || {
            printf '9container: not a directory: %s\n' "$workdir" >&2; return 1; }
        # canonical absolute path — the banner shows the real host path
        workdir=$(cd -- "$workdir" && pwd -P) || return 1
        _9container_run+=(-v "$workdir:/work" -w /work
            -e "T9C_WORKDIR=$workdir" -e "T9C_SCRATCH=$scratch")
    fi
    _9container_run+=("$image" /bin/sh -c
        "if [ \"\$T9C_SCRATCH\" = 1 ]; then printf 'host system: \\033]8;;file://%s\\033\\\\%s\\033]8;;\\033\\\\\ncontainer:   /work — deleted when this container exits.\\nCopy anything you want to keep elsewhere first.\\n\\n' \"\$T9C_WORKDIR\" \"\$T9C_WORKDIR\"; elif [ -n \"\$T9C_WORKDIR\" ]; then printf 'host system: \\033]8;;file://%s\\033\\\\%s\\033]8;;\\033\\\\\ncontainer:   /work — writes here persist on the host.\\nAnything outside /work is discarded when the container exits.\\n\\n' \"\$T9C_WORKDIR\" \"\$T9C_WORKDIR\"; else printf 'Disposable container — anything you create here is discarded on exit.\\nTo share files with the host: 9container <image> <dir> mounts <dir> at /work.\\n\\n'; fi; export PATH="/work:\$PATH"; if command -v pwsh >/dev/null 2>&1; then exec pwsh; fi; if command -v bash >/dev/null 2>&1; then printf 'export PATH=/work:\$PATH\nPS1=\042[\\\\u@\\\\h \\\\w]\\\\$ \042\n' > /tmp/.9c-rc; exec bash --rcfile /tmp/.9c-rc -i; fi; printf 'export PATH=/work:\$PATH\n' > /tmp/.9c-env; ENV=/tmp/.9c-env exec sh")
}

_9container_menu() {
    local i=1 entry
    printf 'Container distros (9container <name> or a full image):\n'
    for entry in "${_9container_images[@]}"; do
        printf '  %-13s %s\n' "${entry%%=*}" "${entry#*=}"
    done
}

_9container_saved_dir() {
    printf '%s/9container-saved' "${XDG_CONFIG_HOME:-$HOME/.config}/terminal9"
}

# Numbered pick over the saved registry; prints the chosen name on stdout.
_9container_pick_saved() {  # $1=verb shown in the prompt
    local registry=$(_9container_saved_dir) f pick n=1 names=()
    [[ -d $registry ]] || return 1
    for f in "$registry"/*; do
        [[ -f $f && $f != *.work ]] || continue
        names+=("${f##*/}")
    done
    ((${#names[@]})) || return 1
    printf 'Saved containers:\n' >&2
    for f in "${names[@]}"; do
        printf '  %2d) %s\n' "$n" "$f" >&2; ((n++))
    done
    read -r -p "$1 which [1-${#names[@]}]? " pick || return 1
    [[ $pick =~ ^[0-9]+$ ]] && (( pick >= 1 && pick <= ${#names[@]} )) || return 1
    printf '%s' "${names[pick-1]}"
}

# An in-container `9container open <n>` drops .open-req-<n> into the shared
# saved-registry dir; this pane-side loop claims it and spawns a window
# whose panes run the saved container (same trick as --window).
_9container_open_watcher() {
    local registry=$(_9container_saved_dir) dir=$_9container_dir
    mkdir -p -- "$registry" 2>/dev/null
    ( while kill -0 $$ 2>/dev/null; do
        for f in "$registry"/.open-req-*; do
            [[ -f $f ]] || continue
            rn=${f##*/.open-req-}
            rm -f -- "$f" 2>/dev/null || continue
            rimage=$(sed -n 's/^image=//p' "$registry/$rn" 2>/dev/null)
            rwd=$(sed -n 's/^workdir=//p' "$registry/$rn" 2>/dev/null)
            [[ -n $rimage ]] || continue
            [[ -z $rwd || -d $rwd ]] || rwd=    # stale scratch dirs are gone
            ( env "T9C_IMAGE=$rimage" "T9C_WORKDIR=$rwd" \
                  T9C_ENGINE=$(_9container_engine) T9C_SCRATCH=0 "T9C_NAME=$rn" \
                  SHELL="$dir/9container-shell" terminal9 >/dev/null 2>&1 & )
        done
        sleep 1
      done ) & disown
}

_9container_save() {
    local name=${1-} want=${2-} engine ctr registry image workdir running=()
    if [[ -z $name ]]; then
        name=$(_9container_pick_saved "Save over") || {
            printf '9container: nothing saved to overwrite — give a name: 9container save <name>\n' >&2
            return 1; }
    fi
    [[ $name =~ ^[A-Za-z0-9._-]+$ ]] || {
        printf '9container: bad save name %q — letters, digits, . _ - only.\n' "$name" >&2
        return 2; }
    engine=$(_9container_engine) || {
        printf '9container: podman or docker is required — run 9container install.\n' >&2
        return 1; }
    # Inside a 9container the run env names it; on a host pane auto-pick when
    # exactly one is running, else list and ask.
    ctr=${T9C_CONTAINER-}
    if [[ -n $want ]]; then
        # explicit container name/id — or a pane PID (t9c-<pane>-<rand>)
        # — beats the current-container guess
        [[ $want =~ ^[0-9]+$ ]] && want="t9c-$want-"
        mapfile -t running < <("$engine" ps --filter name="$want" --format '{{.Names}}')
        ((${#running[@]})) || { printf '9container: no running container %q.\n' "$want" >&2; return 1; }
        ctr=${running[0]}
    elif [[ -z $ctr ]]; then
        local line n img status ppid
        mapfile -t running < <("$engine" ps --filter name=t9c- \
            --format '{{.Names}}|{{.Image}}|{{.Status}}')
        case ${#running[@]} in
            0) printf '9container: nothing running to save.\n' >&2; return 1 ;;
            1) ctr=${running[0]%%|*} ;;
            *) printf '9container: %d running — pick one by pane:\n' ${#running[@]} >&2
               for line in "${running[@]}"; do
                   n=${line%%|*}; line=${line#*|}
                   img=${line%%|*}; status=${line#*|}
                   ppid=${n#t9c-}; ppid=${ppid%-*}
                   printf '  pane %-8s %-34s %s\n' "$ppid" "$img" "$status" >&2
               done
               printf '  9container save %s <pane>   e.g. 9container save %s %s\n' \
                   "$name" "$name" "${ppid}" >&2
               return 2 ;;
        esac
    fi
    image=localhost/9container-saved/$name
    "$engine" commit --pause "$ctr" "$image" || return 1
    registry=$(_9container_saved_dir)
    mkdir -p -- "$registry" || return 1
    workdir=$("$engine" inspect -f '{{range .Mounts}}{{if eq .Destination "/work"}}{{.Source}}{{end}}{{end}}' "$ctr" 2>/dev/null)
    # scratch dirs are reaped with the container — keep a copy under the
    # save name, like 9save does for sandbox workspaces
    if [[ $workdir == "$HOME"/scratch-* && -d $workdir ]]; then
        rm -rf -- "$registry/$name.work"
        cp -a "$workdir" "$registry/$name.work" && workdir=$registry/$name.work
    fi
    printf 'image=%s\nworkdir=%s\n' "$image" "$workdir" > "$registry/$name" || return 1
    printf '9container: saved %s as %s — reopen with: 9container open %s\n' "$ctr" "$image" "$name"
}

_9container_open() {
    local name=${1-} registry entry image= workdir= k v rc
    if [[ -z $name ]]; then
        name=$(_9container_pick_saved "Open") || {
            printf '9container: no saved containers.\n' >&2
            return 1; }
    fi
    registry=$(_9container_saved_dir)
    entry=$registry/$name
    [[ -f $entry && ! -L $entry ]] || {
        printf '9container: no saved container %q — see 9container saved.\n' "$name" >&2
        return 1; }
    while IFS== read -r k v; do
        case $k in image) image=$v ;; workdir) workdir=$v ;; esac
    done < "$entry"
    [[ -n $image ]] || { printf '9container: corrupt save entry %s\n' "$entry" >&2; return 1; }
    if [[ -n $workdir && ! -d $workdir ]]; then
        printf '9container: saved workdir %s is gone — opening without it.\n' "$workdir" >&2
        workdir=
    fi
    /usr/bin/sudo -p 'Terminal9: launch 9container (sudo password): ' -v || return 1
    _9container_run_args "$image" "${workdir-}" 0 "$name" || return 1
    printf 'Terminal9: reopening saved container %s — exit to return to a regular shell.\n' "$name"
    _9container_open_watcher
    trap '' INT
    "${_9container_run[@]}"
    rc=$?
    trap - INT
    return "$rc"
}

_9container_delete() {
    local name=${1-} registry entry engine image
    if [[ -z $name ]]; then
        name=$(_9container_pick_saved "Delete") || {
            printf '9container: no saved containers.\n' >&2
            return 1; }
    fi
    registry=$(_9container_saved_dir)
    entry=$registry/$name
    [[ -f $entry && ! -L $entry ]] || {
        printf '9container: no saved container %q.\n' "$name" >&2
        return 1; }
    engine=$(_9container_engine) || return 1
    image=$(sed -n 's/^image=//p' "$entry")
    [[ -n $image ]] && "$engine" rmi "$image" >/dev/null 2>&1
    rm -f -- "$entry"
    [[ -d $registry/$name.work ]] && rm -rf -- "$registry/$name.work"
    printf '9container: deleted save %s.\n' "$name"
}

_9container_saved_list() {
    local registry=$(_9container_saved_dir) f n=0
    [[ -d $registry ]] || { printf 'No saved containers.\n'; return 0; }
    for f in "$registry"/*; do
        [[ -f $f && ! -L $f && $f != *.work ]] || continue
        printf '  %-16s %s  workdir=%s\n' "${f##*/}"             "$(sed -n 's/^image=//p' "$f")" "$(sed -n 's/^workdir=//p' "$f")"
        ((n++))
    done
    (( n )) || printf 'No saved containers.\n'
}

_9container_install_bundle() {
    local root
    root=$(cd -- "$(dirname -- "$1")" && pwd -P) || return 1
    local plugin_dir=${XDG_CONFIG_HOME:-$HOME/.config}/terminal9/plugins
    local f
    for f in 9cmd 9container-shell; do
        if [[ -f $root/$f ]]; then
            cp -- "$root/$f" "$plugin_dir/$f" || return 1
        fi
    done
    if [[ ! -x $plugin_dir/9cmd ]]; then
        if [[ -f $root/9cmd.c ]] && command -v cc >/dev/null; then
            cc -static -O2 -s -o "$plugin_dir/9cmd" "$root/9cmd.c" 2>/dev/null ||
            cc -O2 -s -o "$plugin_dir/9cmd" "$root/9cmd.c" ||
                printf '9container: could not build 9cmd; in-container 9* commands disabled.\n' >&2
        else
            printf '9container: 9cmd not found; in-container 9* commands disabled.\n' >&2
        fi
    fi
    chmod +x "$plugin_dir/9cmd" "$plugin_dir/9container-shell" 2>/dev/null
    _9container_write_manifest || return 1
    printf '9container: installed. Run "9container pull" to prefetch the distro menu.\n'
}

_9container_write_manifest() {
    local plugin_dir=${XDG_CONFIG_HOME:-$HOME/.config}/terminal9/plugins
    local manifest=$plugin_dir/9container.bash.manifest temporary
    [[ -d $plugin_dir && ! -L $plugin_dir ]] || return 0
    if [[ -e $manifest && ( ! -f $manifest || ! -w $manifest ||
          -L $manifest || -d $manifest ) ]]; then
        printf '9container: unsafe plugin cleanup manifest path: %s\n' \
            "$manifest" >&2
        return 1
    fi
    temporary=$(mktemp "$plugin_dir/.9container-cleanup.XXXXXX") || return 1
    {
        printf 'terminal9-plugin-cleanup-v1\n'
        printf '# version 1.3\n'
        printf 'file 9cmd\n'
        printf 'file 9cmd.c\n'
        printf 'file 9container-shell\n'
    } > "$temporary" &&
        mv -f -- "$temporary" "$manifest" || {
            rm -f -- "$temporary"
            printf '9container: could not register the plugin cleanup manifest.\n' >&2
            return 1
        }
}

# Install path: `plugin /path/9container.bash` copies this file, then
# re-sources it with FUNCNAME[1]==plugin — copy the sidecars alongside.
if [[ ${FUNCNAME[1]-} == plugin && -n ${source_file-} ]]; then
    _9container_install_bundle "$source_file" || return 1
elif [[ ! -f $_9container_dir/9cmd || ! -f $_9container_dir/9container-shell ]]; then
    printf '9container: incomplete installation. Reinstall with plugin from the full bundle.\n' >&2
fi

_9container_help_section() {
    cat <<'HELP'

 9CONTAINER — distro container panes (podman/docker required)
   9container                load the plugin + pick a distro image — e.g. 9container
   9container <image>        run <image> in this pane; exit returns to a host shell
                            e.g. 9container alpine, 9container rhel9
   9container <i> <dir>      also bind-mount <dir> at /work — e.g. 9container fedora ~/src
                            the banner's "host system:" path is a Ctrl+Click
                            link that opens the folder in the file manager
                            (needs terminal9 3.9.32+)
   9container --private <i>  open an unlogged private container window
   9container --window <i>   dedicated window: every pane is the container
   9container <i>            scratch dir at /work — torn down on exit
                            e.g. 9container --window debian
   9container pull           prefetch the menu's images — e.g. 9container pull
   9container install        install podman (asks for your sudo password)
   9container save [n]       commit a running container to localhost/9container-saved/<n>
                            (a scratch /work is copied to <n>.work and kept)
                            (inside it; or on a host pane: 9container save <n> <pane>)
                            no <n>: pick from saved names to overwrite
   9container ls             running containers listed by pane PID
   9container open [n]       reopen a saved container — same /work mount if it exists
                            no <n>: pick from the saved list
   9container delete [n]     remove a saved container image + its registry entry
                            no <n>: pick from the saved list
   9container saved          list saved containers
   9containers               alias for the image menu
   Inside the container the usual 9* commands (9private, 9clear, 9save,
   9open, 9delete, 9netns, 9vm*, 9sandbox-net) still reach the host pane,
   and 9container ls | save [n] | saved | delete [n] | open [n]
   reach the host engine through the mounted API socket.
HELP
}

# Gate like 9lab: commands refuse until `9container` loads the pane.
_9container_gate() {
    if [[ ( $- == *i* || -n ${TERMINAL9_PANE_SOCKET:-} ) && ${_9container_loaded:-0} != 1 ]]; then
        printf 'Run 9container first to load the plugin in this pane.\n' >&2
        return 1
    fi
    return 0
}

9container() {
    local private=0 window=0 scratch=0 image workdir arg scratch_dir= typed= extra=
    if (( $# == 0 )); then
        case " ${TERMINAL9_9HELP_SECTIONS[*]-} " in
            *" _9container_help_section "*) ;;
            *) TERMINAL9_9HELP_SECTIONS+=(_9container_help_section) ;;
        esac
        if ! declare -F 9help >/dev/null; then
            9help() {
                command terminal9 9help "$@" || return $?
                local fn
                for fn in "${TERMINAL9_9HELP_SECTIONS[@]}"; do
                    declare -F "$fn" >/dev/null && "$fn"
                done
            }
        fi
        _9container_loaded=1
        printf '9container loaded — image menu follows; see 9help.\n'
        _9container_menu
        return 0
    fi
    if [[ ( $# == 1 ) && ( $1 == --help || $1 == -h || $1 == help ) ]]; then
        _9container_help_section
        return 0
    fi
    _9container_gate || return 1
    while (($#)); do
        arg=$1; shift
        case $arg in
            --private) private=1 ;;
            --window)  window=1 ;;
            --scratch) scratch=1 ;;
            -*)  printf 'Usage: 9container [--private] [--window] [--scratch] <image> [dir]\n' \
                        '       9container pull | ls | images | install\n' \
                        '       9container save [n] [container] | open <n> | delete [n] | saved\n' >&2; return 2 ;;
            *)
                if [[ -z ${image-} ]]; then image=$arg; typed=$arg
                elif [[ -z ${workdir-} ]]; then workdir=$arg
                elif [[ -z ${extra-} ]]; then extra=$arg
                else printf '9container: too many arguments.\n' >&2; return 2; fi ;;
        esac
    done

    case ${image-} in
        images|'') _9container_menu; return 0 ;;
        save)   _9container_save "${workdir-}" "${extra-}"; return ;;
        open)   _9container_open "${workdir-}"; return ;;
        delete) _9container_delete "${workdir-}"; return ;;
        saved)  _9container_saved_list; return ;;
        pull)
            local engine entry rc=0
            engine=$(_9container_engine) || {
                printf '9container: podman or docker is required — run 9container install.\n' >&2; return 1; }
            for entry in "${_9container_images[@]}"; do
                "$engine" pull "${entry#*=}" || rc=1
            done
            return "$rc" ;;
        ls)
            local engine line n img status ppid
            engine=$(_9container_engine) || return 1
            while IFS= read -r line; do
                n=${line%%|*}; line=${line#*|}
                img=${line%%|*}; status=${line#*|}
                ppid=${n#t9c-}; ppid=${ppid%-*}
                printf 'pane %-8s %-38s %s\n' "$ppid" "$img" "$status"
            done < <("$engine" ps --filter name=t9c- \
                --format '{{.Names}}|{{.Image}}|{{.Status}}')
            return 0 ;;
        install)
            local engine
            if engine=$(_9container_engine) && "$engine" info >/dev/null 2>&1; then
                printf '9container: %s already works — nothing to install.\n' "$engine"
                return 0
            fi
            if [[ ${TERMINAL9_SANDBOX-} == 1 ]]; then
                printf '9container: cannot install inside a sandbox pane.\n' >&2
                return 1
            fi
            # Interactive sudo validation in this pane (cached credentials
            # from 9passwordx satisfy it without prompting).
            /usr/bin/sudo -- apt-get install -y podman || return 1
            _9container_engine || return 1
            printf '9container: podman installed — 9container <image> is ready.\n'
            return 0 ;;
    esac

    if (( scratch )) || [[ -z ${workdir-} ]]; then
        [[ -z ${workdir-} ]] || {
            printf '9container: --scratch and a workdir are mutually exclusive.\n' >&2
            return 2; }
        scratch=1
        # scratch dirs live directly under $HOME (e.g. ~/scratch-f6NF3S)
        # sweep orphans older than 1h (fallback for leaked reapers), then mint
        find "$HOME" -maxdepth 1 -type d -name 'scratch-*' -mmin +60 \
            -exec rm -rf {} + 2>/dev/null
        workdir=$(mktemp -d "$HOME/scratch-XXXXXX") || return 1
        scratch_dir=$workdir
        # detached reaper: when THIS pane dies (kill, window close, crash)
        # the scratch dir still gets removed — pane teardown can't run in
        # a dead shell, so a session-detached watcher does it.
        ( setsid bash -c 'while kill -0 "$1" 2>/dev/null; do sleep 3; done; rm -rf -- "$2"' \
            _ $$ "$scratch_dir" & ) 2>/dev/null
    fi
    image=$(_9container_resolve "$image")
    # Launching a container requires sudo authentication; a cached ticket
    # (9passwordx) satisfies this silently, otherwise it prompts once here.
    /usr/bin/sudo -p 'Terminal9: launch 9container (sudo password): ' -v || return 1
    _9container_run_args "$image" "${workdir-}" "$scratch" "${typed:-$image}" || return 1

    if (( window )); then
        # New terminal9 window whose pane shell IS the container run — the
        # pane registers with the broker normally, so 9* commands work.
        # Foreground launch: the launcher exits right after the sudo gate
        # and the window detaches itself; a backgrounded launcher's sudo
        # prompt would SIGTTIN-stop unseen.
        env T9C_IMAGE=$image T9C_WORKDIR=${workdir-} T9C_ENGINE=$(_9container_engine) \
        T9C_SCRATCH=$scratch T9C_NAME=${typed:-$image} \
        ${private:+TERMINAL9_PANE_PRIVATE=1} \
        SHELL="$_9container_dir/9container-shell" terminal9 >/dev/null || {
            rc=$?
            printf '9container: window launch failed (exit %s) — no window opened.\n' "$rc" >&2
            return "$rc"
        }
        return 0
    fi

    (( private )) && 9private on >/dev/null 2>&1
    printf 'Terminal9: starting container %s — exit to return to a regular shell.\n' "$image"
    # A stray SIGINT must not kill the pane's leader shell — terminal9 turns a
    # dead pane child into a closed window. Shield the shell while the engine
    # owns the tty, then simply return to the existing prompt.
    _9container_open_watcher
    trap '' INT
    "${_9container_run[@]}"
    local rc=$?
    trap - INT
    if [[ -n $scratch_dir && $scratch_dir == */scratch-* && -d $scratch_dir ]]; then
        rm -rf -- "$scratch_dir"
    fi
    return "$rc"
}

9containers() { 9container images; }
