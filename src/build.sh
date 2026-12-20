#!/usr/bin/env bash
#!/bin/bash

set -e
# set -u

export DEBIAN_FRONTEND=noninteractive

# Usage:
#   error MESSAGE
error() {
    echo "::error::$*"
}

# Usage:
#   end_group
end_group() {
    echo "::endgroup::"
}

# Usage:
#   start_group GROUP_NAME
start_group() {
    echo "::group::$*"
}

env() {
    GITHUB_ENV=${GITHUB_ENV:-.env}
    param=$1
    value="${@:2}"
    grep -q "^$param=" $GITHUB_ENV &&
        sed -i "s|^$param=.*|$param=$value|" $GITHUB_ENV ||
        echo "$param=$value" >>$GITHUB_ENV
    export $param="$value"
    echo $param: $value
}
# SUDO=sudo
# command -v sudo &>/dev/null || SUDO=''
run_as_sudo() {
    _SUDO=sudo
    command -v sudo &>/dev/null || _SUDO=''
    echo "Running as sudo: $*"
    # PHẢI quote "$@". Không quote thì mỗi arg còn bị word-split: một sed
    # expression chứa dấu cách, ví dụ
    #   sed -i -e 's| buster/updates| buster/updates|g' file
    # bị tách thành nhiều arg và sed chết:
    #   sed: -e expression #5, char 2: unterminated `s' command
    # Đã gặp thật ở job archive-keyring buster, run 50275577359.
    if [[ $EUID -ne 0 ]]; then
        $_SUDO "$@"
    else
        "$@"
    fi
}
SUDO=${SUDO:-'run_as_sudo'}

start_group Dynamically set environment variable
# directory
env source_dir $(dirname $(realpath "$BASH_SOURCE"))
env source_var $(realpath $source_dir/var)
env source_lib $(realpath $source_dir/var/lib)
env debian_dir $(realpath $source_dir/debian)
env build_dir $(realpath $source_dir/build)
env pwd_dir $(realpath $(dirname $source_dir))
env dists_dir $(realpath $pwd_dir/dists)
env ppa_dir $(realpath $pwd_dir/ppa)

# user evironment
env email ductn@diepxuan.com
env DEBEMAIL ductn@diepxuan.com
env EMAIL ductn@diepxuan.com
env DEBFULLNAME Tran Ngoc Duc
env NAME Tran Ngoc Duc
env GIT_COMMITTER_MESSAGE $GIT_COMMITTER_MESSAGE

# gpg key
env GPG_KEY_ID $GPG_KEY_ID
env GPG_KEY $GPG_KEY
env DEB_SIGN_KEYID $DEB_SIGN_KEYID

# debian
env changelog $(realpath $debian_dir/changelog)
env control $(realpath $debian_dir/control)
env controlin $(realpath $debian_dir/control.in)
env rules $(realpath $debian_dir/rules)
env timelog "$(Lang=C date -R)"

# plugin
env repository ${repository:-diepxuan/$MODULE}
env owner $(echo $repository | cut -d '/' -f1)
env project $(echo $repository | cut -d '/' -f2)
env module $(echo $project | sed 's/^php-//g')

REPO_URL="https://ppa.diepxuan.com/"

# os evironment
[[ -f /etc/os-release ]] && . /etc/os-release
[[ -f /etc/lsb-release ]] && . /etc/lsb-release
CODENAME=${CODENAME:-$DISTRIB_CODENAME}
CODENAME=${CODENAME:-$VERSION_CODENAME}
CODENAME=${CODENAME:-$UBUNTU_CODENAME}

RELEASE=${RELEASE:-$(echo $DISTRIB_DESCRIPTION | awk '{print $2}')}
RELEASE=${RELEASE:-$(echo $VERSION | awk '{print $1}')}
RELEASE=${RELEASE:-$(echo $PRETTY_NAME | awk '{print $2}')}
RELEASE=${RELEASE:-${DISTRIB_RELEASE}}
RELEASE=${RELEASE:-${VERSION_ID}}
# RELEASE=$(echo "$RELEASE" | awk -F. '{print $1"."$2}')
RELEASE=$(echo "$RELEASE" | cut -d. -f1-2)
RELEASE=$(echo "$RELEASE" | tr '[:upper:]' '[:lower:]')
RELEASE=${RELEASE//[[:space:]]/}
RELEASE=${RELEASE%.}

DISTRIB=${DISTRIB:-$DISTRIB_ID}
DISTRIB=${DISTRIB:-$ID}
DISTRIB=$(echo "$DISTRIB" | tr '[:upper:]' '[:lower:]')

# Runner ubuntu-latest hiện là 26.04 "resolute" nhưng PPA chỉ tới plucky.
case "$CODENAME" in
    buster|bullseye|bookworm|trixie|bionic|focal|jammy|noble|oracular|plucky) ;;
    resolute)
        echo "::warning::runner is $CODENAME (Ubuntu $RELEASE); PPA stops at plucky, publishing as plucky"
        CODENAME=plucky
        RELEASE=25.04
        ;;
    *)
        echo "::error::Unsupported codename $CODENAME (DISTRIB=$DISTRIB RELEASE=$RELEASE)"
        exit 1
        ;;
esac

env CODENAME $CODENAME
env RELEASE $RELEASE
env DISTRIB $DISTRIB
end_group

cd $source_dir

start_group "EOL archive fallback"
# buster / bullseye / oracular đã EOL: deb.debian.org và archive.ubuntu.com
# không còn Release nên apt update chết:
#   E: The repository 'http://deb.debian.org/debian buster Release'
#      does not have a Release file.
#   Error: The repository 'http://archive.ubuntu.com/ubuntu oracular Release'
#      does not have a Release file.
#   E: Unable to locate package build-essential
#
# Quyết định bằng cách chạy `apt-get update` thật rồi đọc lỗi của nó (không
# probe từng dists/Release - bullseye vẫn 200 dù .deb 404).
switch_apt_to_archive() {
    local out suite

    case "$DISTRIB" in
        debian)
            # Debian: chuyển THẲNG cho buster/bullseye, không chờ apt báo lỗi.
            # bullseye vẫn 200 cho Release nhưng file .deb cụ thể 404 (đo
            # 2026-12-18); trigger theo `apt-get update` bỏ sót nó, chỉ lộ ở
            # bước install (run 50275577359).
            case "$CODENAME" in
                buster|bullseye) ;;
                *) return 0 ;;
            esac
            suite="$(case "$CODENAME" in buster) echo "$CODENAME/updates" ;; *) echo "$CODENAME-security" ;; esac)"
            echo "::warning::$CODENAME is past EOL; switching to archive.debian.org"
            for f in /etc/apt/sources.list /etc/apt/sources.list.d/*.list /etc/apt/sources.list.d/*.sources; do
                [[ -f "$f" ]] || continue
                run_as_sudo sed -i \
                    -e 's|https\?://deb\.debian\.org/debian|http://archive.debian.org/debian|g' \
                    -e 's|https\?://security\.debian\.org/debian-security|http://archive.debian.org/debian-security|g' \
                    -e "s|/dists/$CODENAME/updates|/dists/$suite|g" \
                    -e "s|/dists/$CODENAME-security|/dists/$suite|g" \
                    -e "s| $CODENAME/updates| $suite|g" \
                    -e "s| $CODENAME-security| $suite|g" \
                    "$f" || true
            done
            echo "Acquire::Check-Valid-Until \"0\";" | run_as_sudo tee -a /etc/apt/apt.conf.d/99archive >/dev/null
            echo "Acquire::AllowInsecureRepositories \"true\";" | run_as_sudo tee -a /etc/apt/apt.conf.d/99archive >/dev/null
            echo "APT::Get::AllowUnauthenticated \"true\";" | run_as_sudo tee -a /etc/apt/apt.conf.d/99archive >/dev/null
            ;;
        ubuntu)
            out=$(run_as_sudo apt-get update 2>&1 || true)
            grep -qiE 'does not have a Release file|no longer has a Release|is not valid yet' <<<"$out" || return 0
            echo "::warning::$CODENAME is no longer on archive.ubuntu.com; switching to old-releases.ubuntu.com"
            for f in /etc/apt/sources.list /etc/apt/sources.list.d/*.list /etc/apt/sources.list.d/*.sources; do
                [[ -f "$f" ]] || continue
                run_as_sudo sed -i \
                    -e 's|http://archive\.ubuntu\.com/ubuntu|http://old-releases.ubuntu.com/ubuntu|g' \
                    -e 's|http://security\.ubuntu\.com/ubuntu|http://old-releases.ubuntu.com/ubuntu|g' \
                    "$f" || true
            done
            ;;
        *)
            return 0
            ;;
    esac
}
switch_apt_to_archive
end_group

start_group Install Build Source Dependencies
APT_CONF_FILE=/etc/apt/apt.conf.d/50build-deb-action

cat | $SUDO tee "$APT_CONF_FILE" <<-EOF
APT::Get::Assume-Yes "yes";
APT::Install-Recommends "no";
Acquire::Languages "none";
quiet "yes";
EOF

# debconf has priority “required” and is indirectly depended on by some
# essential packages. It is reasonably safe to blindly assume it is installed.
printf "man-db man-db/auto-update boolean false\n" | $SUDO debconf-set-selections

$SUDO apt update || true
$SUDO apt-get install -y build-essential debhelper fakeroot gnupg reprepro wget curl git sudo locales
$SUDO apt-get install -y lsb-release ca-certificates curl jq

$SUDO apt update || true
# In theory, explicitly installing dpkg-dev would not be necessary. `apt-get
# build-dep` will *always* install build-essential which depends on dpkg-dev.
# But let’s be explicit here.
# shellcheck disable=SC2086
$SUDO apt install -y debhelper-compat dpkg-dev libdpkg-perl dput tree devscripts
$SUDO apt install -y libdistro-info-perl
$SUDO apt install $INPUT_APT_OPTS -- $INPUT_EXTRA_BUILD_DEPS

# shellcheck disable=SC2086
# Copy control.in to control if exists
[[ -f $controlin ]] && cat $controlin | tee $control
$SUDO apt build-dep $INPUT_APT_OPTS -- "$source_dir" || true
end_group

start_group "GPG/SSH Configuration"
if ! gpg --list-keys --with-colons | grep -q "fpr"; then
    echo "$GPG_KEY====" | tr -d '\n' | fold -w 4 | sed '$ d' | tr -d '\n' | fold -w 76 | base64 -di | gpg --batch --import || true
fi

# Lấy danh sách tất cả GPG key IDs
KEYS=$(gpg --list-secret-keys --keyid-format=long | awk '/sec/{print $2}' | cut -d'/' -f2)

# Lặp qua từng key và chỉnh sửa
for KEY in $KEYS; do
    # `expire 0 / save` KHÔNG phải no-op: nó ký lại binding (uid self-sig
    # 0x13 + subkey binding 0x18) theo thời gian hiện tại. Keyring được
    # `gpg --export` vào package bên dưới, nên nếu ký lại theo giờ chạy thì
    # binding trong package đổi mỗi lần build — và APT Debian 13 (sqv/Sequoia)
    # từ chối InRelease ký trước binding mới:
    #   Signing key on C8BD5D6C... is not bound:
    #     No binding signature at time 2026-12-14T03:19:15Z
    # Vì vậy ký lại tại một mốc CỐ ĐỊNH để export giữ nguyên binding. Mốc phải
    # >= uid binding hiện có (không backdate được) và > thời điểm tạo
    # key/subkey (bằng đúng thời điểm tạo thì gpg báo `Time conflict`).
    target_ts=$(gpg --with-colons --list-secret-keys "$KEY" 2>/dev/null |
        awk -F: '
          $1 == "sec" || $1 == "ssb" { if ($6 + 1 > t) t = $6 + 1 }
          $1 == "uid" { if ($6 > t) t = $6 }
          END { print t }
        ')

    if [ -n "$target_ts" ]; then
        echo "Ký lại expire tại mốc ổn định: $target_ts"

        # Cập nhật expiration date của subkey
        gpg --batch --faked-system-time "${target_ts}!" --command-fd 0 --edit-key "$KEY" <<EOF || true
key 1
expire
0
save
EOF

        # Cập nhật expiration date của key chính
        gpg --batch --faked-system-time "${target_ts}!" --command-fd 0 --edit-key "$KEY" <<EOF || true
expire
0
save
EOF
    else
        echo "Không đọc được mốc ký lại của $KEY — bỏ qua expire."
    fi

    # Đặt key thành Ultimate Trust
    gpg --batch --command-fd 0 --edit-key "$KEY" <<EOF
trust
5
save
EOF
done

gpg --list-secret-keys --keyid-format=long
if gpg --list-secret-keys --keyid-format=long | grep -q "sec"; then
    export DEB_SIGN_KEYID=$(gpg --list-keys --with-colons --fingerprint | awk -F: '/fpr:/ {print $10; exit}')
fi

# Keyring của package là FILE TĨNH trong repo nguồn (src/keyrings/diepxuan.gpg),
# KHÔNG export từ secret key trong CI.
#
# Lý do: `expire 0 / save` trên secret key ký lại binding signature (uid 0x13
# + subkey 0x18) theo thời gian chạy, nên keyring sinh từ secret mỗi lần build
# một khác. APT Debian 13 dùng sqv (Sequoia) đòi binding phải có hiệu lực TẠI
# thời điểm chữ ký InRelease, nên client giữ InRelease cũ sẽ chết với
#   Signing key on C8BD5D6C... is not bound:
#     No binding signature at time 2026-12-14T03:19:15Z
# (đo 2026-12-18: binding churn 2025-03-31 -> 2026-12-17 -> 2026-12-18).
# File tĩnh giữ binding 2025-03-31 nên verify được cả InRelease cũ lẫn mới và
# giống nhau qua mọi lần build, mọi codename.
KEYRING_SRC="$source_dir/keyrings/diepxuan.gpg"
if [[ ! -f "$KEYRING_SRC" ]]; then
    echo "::error::Thiếu keyring tĩnh $KEYRING_SRC"
    exit 1
fi
mkdir -p "$source_dir/usr/share/keyrings"
cp -f "$KEYRING_SRC" "$source_dir/usr/share/keyrings/diepxuan.gpg"
gpg --show-keys --with-colons --fingerprint "$source_dir/usr/share/keyrings/diepxuan.gpg" \
    | awk -F: '$1 == "fpr" { print "Keyring fingerprint: " $10; exit }'
end_group

start_group View Source Code
echo $source_dir
ls -la $source_dir
echo $debian_dir
ls -la $debian_dir
end_group

start_group Update Package Configuration in Changelog
# Determine release_tag and package_clog from GitHub events or fallback to changelog

# Helper function to check if string is empty or only contains whitespace
is_empty_or_whitespace() {
    local str="$1"
    [[ -z "${str// }" ]] && [[ -z "${str//\t}" ]] && [[ -z "${str//\n}" ]] && return 0
    return 1
}

# Chỉ release/tag build được override version từ GitHub release metadata.
# Push và pull_request phải dùng đúng version trong debian/changelog: trước đây
# cả push cũng lấy `releases/latest`, nên sau khi phát hành 1.0.3 mọi lần
# rebuild đều quay về 1.0.3 (publish skip vì version đã có) — version trong
# changelog không bao giờ lên được.
if [[ "$GITHUB_EVENT_NAME" == "release" ]] || [[ -n "$GITHUB_REF" && "$GITHUB_REF" == refs/tags/* ]]; then
    REPO_OWNER=$(echo $repository | cut -d '/' -f1)
    REPO_NAME=$(echo $repository | cut -d '/' -f2)

    # Get latest release or specific release
    if [[ -n "$GITHUB_REF" && "$GITHUB_REF" == refs/tags/* ]]; then
        TAG_NAME=${GITHUB_REF#refs/tags/}
        RELEASE_INFO=$(curl -s "https://api.github.com/repos/${REPO_OWNER}/${REPO_NAME}/releases/tags/${TAG_NAME}")
    else
        RELEASE_INFO=$(curl -s "https://api.github.com/repos/${REPO_OWNER}/${REPO_NAME}/releases/latest")
    fi

    # Extract release_tag (version) from release
    if [[ -n "$RELEASE_INFO" ]]; then
        RELEASE_TAG=$(echo "$RELEASE_INFO" | jq -r '.tag_name // empty' 2>/dev/null | sed 's/^v//')
        RELEASE_BODY=$(echo "$RELEASE_INFO" | jq -r '.body // empty' 2>/dev/null || echo "")

        if ! is_empty_or_whitespace "$RELEASE_TAG"; then
            release_tag="$RELEASE_TAG"
            echo "release_tag from GitHub: $release_tag"
        fi

        if ! is_empty_or_whitespace "$RELEASE_BODY"; then
            package_clog="$RELEASE_BODY"
            echo "package_clog from GitHub release: $package_clog"
        fi
    fi
fi

# Fallback to changelog if not set
release_tag=${release_tag:-$(cat $changelog | head -n 1 | awk '{print $2}' | sed 's|[()]||g')}

# Get changelog notes (line 3 to before the -- line)
CHANGELOG_NOTES=$(cat $changelog | head -n 1 | sed -n '3,/-- /p' | sed '3,$d' | sed 's/^[ \t]*//;s/[ \t]*$//')
is_empty_or_whitespace "$package_clog" && package_clog=$CHANGELOG_NOTES
is_empty_or_whitespace "$package_clog" && package_clog='Update package'

echo "release_tag: $release_tag+$DISTRIB~$RELEASE"
echo "package_clog: $package_clog"
dch --newversion $release_tag+$DISTRIB~$RELEASE --distribution $CODENAME "$package_clog" -b
end_group

start_group Show log
echo $control
cat $control || true
echo $controlin
cat $controlin || true
echo $rules
cat $rules || true
end_group

start_group Show changelog
cat $changelog
end_group

start_group Show package changelog
echo $package_clog
end_group

start_group log GPG key before build
gpg --list-secret-keys --keyid-format=long
end_group

start_group Building package binary
dpkg-parsechangelog
# shellcheck disable=SC2086
dpkg-buildpackage --force-sign || dpkg-buildpackage --force-sign -d
# shellcheck disable=SC2086
dpkg-buildpackage --force-sign -S || dpkg-buildpackage --force-sign -S -d
end_group

start_group Move build artifacts
regex='^php.*(.deb|.ddeb|.buildinfo|.changes|.dsc|.tar.xz|.tar.gz|.tar.[[:alpha:]]+)$'
regex='.*(.deb|.ddeb|.buildinfo|.changes|.dsc|.tar.xz|.tar.gz|.tar.[[:alpha:]]+)$'
mkdir -p $dists_dir

while read -r file; do
    mv -vf "$source_dir/$file" "$dists_dir/" || true
done < <(ls $source_dir/ | grep -E $regex)

while read -r file; do
    mv -vf "$pwd_dir/$file" "$dists_dir/" || true
done < <(ls $pwd_dir/ | grep -E $regex)

ls -la $dists_dir
end_group

start_group "Publish Package to Launchpad (disabled)"
# dput lên Launchpad đang TẮT - kênh publish là reprepro trong
# diepxuan/.github. Đường cũ này vẫn chạy thật: log job debian~12 có
#   Uploading to caothu91ppa (via ftp to ppa.launchpad.net):
#     Uploading diepxuan-archive-keyring_1.0.3+debian~12.dsc: done.
# nên tạo thêm một kênh publish song song ngoài ý muốn.
# Bật lại bằng DPUT_ENABLED=true khi cần.
DPUT_ENABLED=${DPUT_ENABLED:-false}
if [[ "${DPUT_ENABLED}" != "true" ]]; then
    echo "dput is disabled (DPUT_ENABLED=${DPUT_ENABLED}); skipping Launchpad upload."
else
    cat | tee ~/.dput.cf <<-EOF
[caothu91ppa]
fqdn = ppa.launchpad.net
method = ftp
incoming = ~caothu91/ubuntu/ppa/
login = anonymous
allow_unsigned_uploads = 0
EOF
    while read -r package; do
        dput caothu91ppa "$dists_dir/$package" || true
    done < <(ls "$dists_dir" | grep -E '.*(_source.changes)$')
fi
end_group
