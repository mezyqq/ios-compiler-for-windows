#!/bin/sh
# Packs a built ipasl into release files.
#   sh sideload/pkg/unix.sh <path/to/ipasl> <os> <arch> <outdir>
#   os: linux | freebsd | macos
# linux   -> .tar.gz + .deb + .rpm + .pkg.tar.zst (Arch), via fpm if it is installed
# freebsd -> .tar.gz + .pkg (pkg create)
# macos   -> .tar.gz + .pkg (pkgbuild)
set -eu

BIN=$1; OS=$2; ARCH=$3; OUT=$4
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
VER=$(sed -n 's/^version = "\(.*\)"/\1/p' "$ROOT/sideload/Cargo.toml" | head -n 1)
NAME="ipasl-$VER-$OS-$ARCH"
DESC="Sideload iOS apps with a free Apple ID: sign, patch, install, refresh"
URL="https://github.com/mezyqq/ios-compiler-for-windows"
mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

case $OS in
	linux)   PREFIX=/usr ;;
	*)       PREFIX=/usr/local ;;
esac

# file tree as it ends up on disk
S="$WORK/stage"
mkdir -p "$S$PREFIX/bin" "$S$PREFIX/share/doc/ipasl" \
	"$S$PREFIX/share/bash-completion/completions" \
	"$S$PREFIX/share/zsh/site-functions" \
	"$S$PREFIX/share/fish/vendor_completions.d"
install -m 755 "$BIN" "$S$PREFIX/bin/ipasl"
"$BIN" completions bash > "$S$PREFIX/share/bash-completion/completions/ipasl"
"$BIN" completions zsh  > "$S$PREFIX/share/zsh/site-functions/_ipasl"
"$BIN" completions fish > "$S$PREFIX/share/fish/vendor_completions.d/ipasl.fish"
cp "$ROOT/sideload/README.md" "$ROOT/docs/FEATURES.md" "$ROOT/LICENSE" "$S$PREFIX/share/doc/ipasl/"

# plain archive: binary + docs + completions in one folder
T="$WORK/$NAME"
mkdir -p "$T/completions"
install -m 755 "$BIN" "$T/ipasl"
cp "$ROOT/sideload/README.md" "$ROOT/docs/FEATURES.md" "$ROOT/LICENSE" "$T/"
cp "$S$PREFIX/share/bash-completion/completions/ipasl" "$T/completions/ipasl.bash"
cp "$S$PREFIX/share/zsh/site-functions/_ipasl" "$T/completions/_ipasl"
cp "$S$PREFIX/share/fish/vendor_completions.d/ipasl.fish" "$T/completions/"
tar -C "$WORK" -czf "$OUT/$NAME.tar.gz" "$NAME"
echo "packed $OUT/$NAME.tar.gz"

case $OS in
linux)
	if ! command -v fpm >/dev/null 2>&1; then echo "no fpm, only the tarball"; exit 0; fi
	case $ARCH in
		x86_64)  DEB=amd64;  RPM=x86_64;  PAC=x86_64 ;;
		aarch64) DEB=arm64;  RPM=aarch64; PAC=aarch64 ;;
		*)       DEB=$ARCH;  RPM=$ARCH;   PAC=$ARCH ;;
	esac
	common="-s dir -C $S -n ipasl -v $VER --license GPL-3.0-only --url $URL --description \"$DESC\" --maintainer mezyqq"
	eval fpm $common -t deb -a $DEB --deb-recommends usbmuxd -p "$OUT/ipasl_${VER}_${DEB}.deb" usr
	eval fpm $common -t rpm -a $RPM --rpm-os linux -p "$OUT/ipasl-${VER}-1.${RPM}.rpm" usr
	if command -v bsdtar >/dev/null 2>&1 && command -v zstd >/dev/null 2>&1; then
		eval fpm $common -t pacman -a $PAC --pacman-compression zstd -p "$OUT/ipasl-${VER}-1-${PAC}.pkg.tar.zst" usr || echo "pacman package failed, skipped"
	fi
	;;
freebsd)
	FA=$ARCH; [ "$ARCH" = x86_64 ] && FA=amd64
	{
		echo "name: ipasl"
		echo "version: \"$VER\""
		echo "origin: sysutils/ipasl"
		echo "comment: \"$DESC\""
		echo "desc: \"$DESC. USB devices need usbmuxd (pkg install usbmuxd).\""
		echo "maintainer: mezyqq@users.noreply.github.com"
		echo "www: $URL"
		echo "prefix: $PREFIX"
		echo "abi: \"$(pkg config abi)\""
		echo "licenselogic: single"
		echo "licenses: [GPLv3]"
	} > "$WORK/+MANIFEST"
	(cd "$S$PREFIX" && find . -type f | sed 's|^\./||' | sort) > "$WORK/plist"
	mkdir -p "$WORK/pkgout"
	pkg create -M "$WORK/+MANIFEST" -p "$WORK/plist" -r "$S" -o "$WORK/pkgout"
	mv "$WORK"/pkgout/*.pkg "$OUT/ipasl-$VER-freebsd-$FA.pkg"
	echo "packed $OUT/ipasl-$VER-freebsd-$FA.pkg"
	;;
macos)
	pkgbuild --root "$S" --identifier io.github.mezyqq.ipasl --version "$VER" --install-location / "$OUT/ipasl-$VER-macos-$ARCH.pkg"
	echo "packed $OUT/ipasl-$VER-macos-$ARCH.pkg"
	;;
esac
