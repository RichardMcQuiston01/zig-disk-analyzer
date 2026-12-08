#!/usr/bin/env bash
# Build DiskMosaic, asking a few questions first, then offer to start it.
#
# Usage:  ./build.sh        answer the questions
#         ./build.sh -y     take every default and don't start the app
#
# Works on Linux and macOS, and on Windows in Git Bash or MSYS2.
# See GETTING_STARTED.md for what each choice means.

# Empty arrays are expanded as ${a[@]+"${a[@]}"}, since macOS's bash 3.2
# treats "${a[@]}" of an empty array as unset under set -u.
set -uo pipefail
cd "$(dirname "$0")" || exit 1

assume_defaults=false
case "${1:-}" in
    -y | --yes) assume_defaults=true ;;
    -h | --help)
        sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'
        exit 0
        ;;
    "") ;;
    *)
        echo "Unknown option: $1 (try --help)" >&2
        exit 2
        ;;
esac
# Without a terminal to answer from, take the defaults.
[ -t 0 ] || assume_defaults=true

# ask "Question" "default" -> prints the answer, or the default when blank.
ask() {
    local answer=""
    if ! $assume_defaults; then
        read -r -p "$1 " answer
    fi
    echo "${answer:-$2}"
}

# yes_no "Question" "y|n" -> exit status 0 for yes.
yes_no() {
    local hint="[y/N]"
    [ "$2" = "y" ] && hint="[Y/n]"
    case "$(ask "$1 $hint" "$2")" in
        [Yy]*) return 0 ;;
        *) return 1 ;;
    esac
}

fail() {
    echo "Error: $*" >&2
    exit 1
}

# --- Zig -----------------------------------------------------------------------

case "$(uname -s)" in
    Linux*) host=linux ;;
    Darwin*) host=macos ;;
    MINGW* | MSYS* | CYGWIN*) host=windows ;;
    *) host=unknown ;;
esac

# Where Zig's releases are listed. Each entry gives the download address
# and SHA-256 checksum for every system. Can be pointed at a mirror.
zig_index_url="${ZIG_INDEX_URL:-https://ziglang.org/download/index.json}"
# Where a downloaded Zig is unpacked, and where its link goes.
zig_home="${XDG_DATA_HOME:-$HOME/.local/share}/zig"
zig_bin_dir="$HOME/.local/bin"

zig_version_ok() {
    case "$1" in
        0.16.* | 0.17.*) return 0 ;;
        *) return 1 ;;
    esac
}

have() { command -v "$1" >/dev/null 2>&1; }

# sudo, unless already root.
as_root() {
    if [ "$(id -u)" = 0 ]; then "$@"; else sudo "$@"; fi
}

# The package manager command that installs Zig here, or nothing. apt is
# left out: Debian and Ubuntu don't package Zig 0.16 or newer.
package_install_command() {
    if have brew; then echo "brew install zig"
    elif have pacman; then echo "sudo pacman -S --needed zig"
    elif have dnf; then echo "sudo dnf install -y zig"
    elif have zypper; then echo "sudo zypper install -y zig"
    elif have apk; then echo "sudo apk add zig"
    elif have snap; then echo "sudo snap install zig --classic"
    fi
}

zig_instructions() {
    echo
    echo "To install Zig 0.16 or 0.17 yourself:"
    case "$host" in
        windows)
            echo "  - Run: winget install -e --id zig.zig"
            echo "  - Or download it from https://ziglang.org/download/, unpack it, and add the folder to your PATH."
            ;;
        *)
            echo "  - Download it from https://ziglang.org/download/, unpack it, and add the folder to your PATH."
            local package_command
            package_command="$(package_install_command)"
            [ -n "$package_command" ] && echo "  - Or run: $package_command  (check that it gives 0.16 or newer)"
            ;;
    esac
    echo "Then run ./build.sh again."
}

# fetch URL FILE: download with curl or wget.
fetch() {
    if have curl; then curl -fL --progress-bar -o "$2" "$1"
    elif have wget; then wget -q --show-progress -O "$2" "$1"
    else
        echo "Neither curl nor wget is installed." >&2
        return 1
    fi
}

sha256_of() {
    if have sha256sum; then sha256sum "$1" | cut -d' ' -f1
    else shasum -a 256 "$1" | cut -d' ' -f1
    fi
}

# Download the newest Zig 0.17.x or 0.16.x from the official index, check
# its checksum, unpack it under $zig_home and link it into $zig_bin_dir.
download_zig() {
    local arch os
    case "$(uname -m)" in
        x86_64 | amd64) arch=x86_64 ;;
        aarch64 | arm64) arch=aarch64 ;;
        armv7* | armv6*) arch=arm ;;
        i?86) arch=x86 ;;
        riscv64 | loongarch64 | s390x) arch=$(uname -m) ;;
        ppc64le) arch=powerpc64le ;;
        *)
            echo "No Zig download for this processor ($(uname -m))." >&2
            return 1
            ;;
    esac
    case "$host" in
        linux | macos) os=$host ;;
        *)
            echo "Downloading Zig here is supported on Linux and macOS only." >&2
            return 1
            ;;
    esac
    have tar || { echo "tar is needed to unpack Zig." >&2; return 1; }
    if [ "$os" = linux ] && ! have xz; then
        echo "xz is needed to unpack Zig. Install the xz-utils (or xz) package first." >&2
        return 1
    fi

    local work
    work="$(mktemp -d)" || return 1
    # Run in a subshell so the temporary folder is always removed.
    (
        set -e
        echo "Reading $zig_index_url"
        fetch "$zig_index_url" "$work/index.json"
        # Pick the newest 0.17.x or 0.16.x that has a build for this system.
        key="$arch-$os"
        if have python3; then
            release="$(python3 -c '
import json, re, sys
data = json.load(open(sys.argv[1]))
key = sys.argv[2]
versions = [v for v in data if re.fullmatch(r"0\.1[67]\.\d+", v) and key in data[v]]
if versions:
    v = max(versions, key=lambda v: [int(x) for x in v.split(".")])
    print(v, data[v][key]["tarball"], data[v][key]["shasum"])
' "$work/index.json" "$key")"
        elif have jq; then
            release="$(jq -r --arg k "$key" '
                [to_entries[] | select((.key | test("^0\\.1[67]\\.[0-9]+$")) and .value[$k] != null)]
                | sort_by(.key | split(".") | map(tonumber)) | last
                | if . == null then empty else "\(.key) \(.value[$k].tarball) \(.value[$k].shasum)" end' "$work/index.json")"
        else
            echo "python3 or jq is needed to read the Zig download list." >&2
            exit 1
        fi
        if [ -z "$release" ]; then
            echo "No Zig 0.16 or 0.17 download was found for $key." >&2
            exit 1
        fi
        read -r version tarball shasum <<<"$release"
        echo "Downloading Zig $version"
        fetch "$tarball" "$work/zig.tar.xz"
        if [ "$(sha256_of "$work/zig.tar.xz")" != "$shasum" ]; then
            echo "The download's checksum doesn't match, so it wasn't installed." >&2
            exit 1
        fi
        mkdir -p "$zig_home" "$zig_bin_dir"
        tar -xJf "$work/zig.tar.xz" -C "$zig_home"
        folder="$(basename "$tarball" .tar.xz)"
        [ -x "$zig_home/$folder/zig" ] || { echo "The download didn't hold a zig program." >&2; exit 1; }
        ln -sf "$zig_home/$folder/zig" "$zig_bin_dir/zig"
        echo "Installed Zig $version in $zig_home/$folder"
    )
    local status=$?
    rm -rf "$work"
    return $status
}

# Offer the ways to get Zig. Returns 0 once a usable zig is on the PATH.
offer_zig_install() {
    local package_command choice
    package_command="$(package_install_command)"
    if $assume_defaults || [ "$host" = windows ] || [ "$host" = unknown ]; then
        zig_instructions
        return 1
    fi
    echo
    echo "How would you like to get Zig?"
    echo "  1) Download it from ziglang.org into $zig_home (no admin rights needed)"
    if [ -n "$package_command" ]; then
        echo "  2) Install it with: $package_command  (may be older than 0.16)"
    else
        echo "  2) (No package manager with Zig 0.16 was found)"
    fi
    echo "  3) Show the steps to do it myself, and stop"
    choice="$(ask "Choose 1, 2 or 3 [1]:" 1)"
    case "$choice" in
        1)
            download_zig || return 1
            case ":$PATH:" in
                *":$zig_bin_dir:"*) ;;
                *)
                    echo "Note: add $zig_bin_dir to your PATH to use zig outside this script, for example:"
                    echo "  echo 'export PATH=\"\$HOME/.local/bin:\$PATH\"' >> ~/.profile"
                    ;;
            esac
            # Use it now, ahead of any older zig on the PATH.
            export PATH="$zig_bin_dir:$PATH"
            ;;
        2)
            [ -n "$package_command" ] || { zig_instructions; return 1; }
            echo "> $package_command"
            # shellcheck disable=SC2086 # the command is split on purpose
            case "$package_command" in
                sudo\ *) as_root ${package_command#sudo } ;;
                *) $package_command ;; # brew refuses to run as root
            esac || { echo "The install failed." >&2; return 1; }
            ;;
        *)
            zig_instructions
            return 1
            ;;
    esac
    hash -r
    have zig || { echo "zig still isn't on the PATH." >&2; return 1; }
    zig_version_ok "$(zig version)" || {
        echo "That installed Zig $(zig version), which is too old. Run ./build.sh again and choose 1 to download 0.16 or 0.17." >&2
        return 1
    }
}

if ! have zig; then
    echo "Zig isn't installed. DiskMosaic needs Zig 0.16 or 0.17 to build."
    offer_zig_install || exit 1
elif ! zig_version_ok "$(zig version)"; then
    echo "Zig $(zig version) is installed, but DiskMosaic needs Zig 0.16 or 0.17."
    if ! $assume_defaults && yes_no "Get Zig 0.16 or 0.17 now?" y; then
        offer_zig_install || exit 1
    else
        echo "Warning: going on with Zig $(zig version); the build will likely fail." >&2
    fi
fi
echo "Zig $(zig version)"

# --- Linux libraries ---------------------------------------------------------------

# raylib's own build for 64-bit Intel/AMD Linux, from its GitHub release.
raylib_name=raylib-5.5_linux_amd64
raylib_url="https://github.com/raysan5/raylib/releases/download/5.5/$raylib_name.tar.gz"
raylib_sha256=3d95ef03d5b38dfa55c0a16ca122d382134b078f0e5b270b52fe7eae0549c000
raylib_home="${XDG_DATA_HOME:-$HOME/.local/share}/raylib"

download_raylib() {
    local work status
    work="$(mktemp -d)" || return 1
    (
        set -e
        echo "Downloading $raylib_name"
        fetch "$raylib_url" "$work/raylib.tar.gz"
        if [ "$(sha256_of "$work/raylib.tar.gz")" != "$raylib_sha256" ]; then
            echo "The download's checksum doesn't match, so it wasn't used." >&2
            exit 1
        fi
        mkdir -p "$raylib_home"
        tar -xzf "$work/raylib.tar.gz" -C "$raylib_home"
        echo "Unpacked raylib into $raylib_home/$raylib_name"
    )
    status=$?
    rm -rf "$work"
    return $status
}

# The command that installs the OpenGL and X11 development files, or nothing.
linux_libs_command() {
    if have apt-get; then echo "sudo apt-get install -y libgl-dev libx11-dev"
    elif have dnf; then echo "sudo dnf install -y mesa-libGL-devel libX11-devel"
    elif have pacman; then echo "sudo pacman -S --needed libglvnd libx11"
    elif have zypper; then echo "sudo zypper install -y Mesa-libGL-devel libX11-devel"
    elif have apk; then echo "sudo apk add mesa-dev libx11-dev"
    fi
}

# Warn, and offer to install them, when libGL.so or libX11.so is missing.
check_linux_libs() {
    local listing command missing=()
    listing="$( (ldconfig -p || /sbin/ldconfig -p) 2>/dev/null)" || return 0
    [ -n "$listing" ] || return 0
    grep -q 'libGL\.so ' <<<"$listing" || missing+=(OpenGL)
    grep -q 'libX11\.so ' <<<"$listing" || missing+=(X11)
    [ ${#missing[@]} -eq 0 ] && return 0
    command="$(linux_libs_command)"
    echo
    local names="${missing[0]}"
    [ ${#missing[@]} -eq 2 ] && names="${missing[0]} and ${missing[1]}"
    echo "The $names development files are missing, so linking will fail."
    if [ -z "$command" ]; then
        echo "Install your system's OpenGL and X11 development packages (libGL and libX11), then run ./build.sh again." >&2
        return 0
    fi
    if ! $assume_defaults && yes_no "Install them now with: $command ?" y; then
        # shellcheck disable=SC2086 # the command is split on purpose
        as_root ${command#sudo } || fail "The install failed."
    else
        echo "To install them: $command" >&2
    fi
}

# --- What to build for -------------------------------------------------------------

target_args=()
target=$host
if [ "$host" = "unknown" ]; then
    echo "This system ($(uname -s)) isn't one DiskMosaic is built for here."
    target=windows
fi
echo
echo "This computer runs: $host"
if [ "$host" = "linux" ] || [ "$host" = "macos" ]; then
    echo "  1) Build for this computer"
    echo "  2) Build for Windows (x86_64), using the raylib copy in vendor/raylib"
    choice="$(ask "Choose 1 or 2 [1]:" 1)"
else
    # On Windows the two are the same; anywhere else only Windows builds.
    choice=1
    [ "$host" = "unknown" ] && choice=2
fi
case "$choice" in
    1) ;;
    2)
        target=windows
        target_args=(-Dtarget=x86_64-windows-gnu)
        ;;
    *) fail "Please choose 1 or 2." ;;
esac

# --- Options -----------------------------------------------------------------------

echo
build_args=()
if yes_no "Release build (fast, no console window on Windows)? No makes a debug build." y; then
    build_args+=(-Doptimize=ReleaseFast)
    build_type=release
else
    build_type=debug
fi

# raylib: Windows has a copy in the repo; Linux and macOS need one.
echo
case "$target" in
    windows) raylib_hint="Leave blank to use the copy in vendor/raylib." ;;
    macos) raylib_hint="Leave blank to use raylib from Homebrew (brew install raylib pkg-config)." ;;
    *) raylib_hint="Leave blank to use a raylib installed on the system (found with pkg-config), or to download one." ;;
esac
echo "raylib 5.5: the folder that holds its lib and include folders."
echo "$raylib_hint"
raylib_path="$(ask "raylib folder (optional):" "")"
# Drop quotes around a pasted path, and expand a leading ~.
raylib_path="${raylib_path#[\"\']}"
raylib_path="${raylib_path%[\"\']}"
raylib_path="${raylib_path/#\~/$HOME}"
if [ -n "$raylib_path" ]; then
    [ -d "$raylib_path/lib" ] && [ -d "$raylib_path/include" ] || fail "\"$raylib_path\" doesn't hold lib and include folders."
    build_args+=("-Draylib_path=$raylib_path")
elif [ "$target" = "linux" ] && ! pkg-config --exists raylib 2>/dev/null; then
    if [ -d "$raylib_home/$raylib_name/lib" ]; then
        raylib_path="$raylib_home/$raylib_name"
        echo "Using the raylib downloaded earlier: $raylib_path"
    elif ! $assume_defaults && [ "$(uname -m)" = x86_64 ] && yes_no "No raylib was found. Download raylib 5.5 from GitHub into $raylib_home?" y; then
        download_raylib || fail "raylib couldn't be downloaded. See GETTING_STARTED.md to set it up yourself."
        raylib_path="$raylib_home/$raylib_name"
    else
        echo "Warning: no raylib was found with pkg-config, so the build will likely fail." >&2
        echo "         Download $raylib_name.tar.gz from https://github.com/raysan5/raylib/releases/tag/5.5," >&2
        echo "         unpack it, and give its folder above. See GETTING_STARTED.md." >&2
    fi
    [ -n "$raylib_path" ] && build_args+=("-Draylib_path=$raylib_path")
fi

# raylib draws with OpenGL on X11, so linking needs their development files.
if [ "$target" = "linux" ] && [ "$host" = "linux" ]; then
    check_linux_libs
fi

echo
run_tests=false
yes_no "Run the tests before building?" n && run_tests=true

# --- Build ---------------------------------------------------------------------------

# On WSL, Zig can't rename folders on Windows drives (/mnt/c, /mnt/d, ...),
# so keep its cache in the Linux home folder. This also keeps it apart from
# the .zig-cache that Windows builds of the same folder use.
if grep -qi microsoft /proc/version 2>/dev/null; then
    case "$PWD" in
        /mnt/*) export ZIG_LOCAL_CACHE_DIR="${ZIG_LOCAL_CACHE_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/diskmosaic-zig}" ;;
    esac
fi

echo
if $run_tests; then
    echo "> zig build test ${target_args[*]-} ${build_args[*]-}"
    zig build test ${target_args[@]+"${target_args[@]}"} ${build_args[@]+"${build_args[@]}"} || fail "The tests failed."
    echo "Tests passed."
fi
echo "> zig build ${target_args[*]-} ${build_args[*]-}"
zig build ${target_args[@]+"${target_args[@]}"} ${build_args[@]+"${build_args[@]}"} || fail "The build failed. See the messages above."

exe=zig-out/bin/diskmosaic
[ "$target" = "windows" ] && exe=zig-out/bin/diskmosaic.exe
echo
echo "Built a $build_type version: $exe"

# --- Start it ------------------------------------------------------------------------

# Only an app built for this computer can run here.
if [ "$target" != "$host" ]; then
    echo "Copy it to a $target computer to run it."
    exit 0
fi
$assume_defaults && exit 0
if yes_no "Start DiskMosaic now?" y; then
    # In its own process and session, so closing this terminal leaves the
    # app open. setsid -f (Linux) has started it before returning; where
    # there is no setsid -f (macOS, Git Bash), nohup does the same job.
    if ! setsid -f "$exe" </dev/null >/dev/null 2>&1; then
        nohup "$exe" </dev/null >/dev/null 2>&1 &
        disown
    fi
    echo "DiskMosaic is starting."
fi
