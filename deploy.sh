#!/usr/bin/env bash
# Update Mikhmon dari GitHub. Jalankan di VPS:
#   sudo ./deploy.sh            cadangkan lalu update
#   sudo ./deploy.sh --check    hanya lihat apakah ada update
#   sudo ./deploy.sh --init     sekali saja, bila folder ini belum berupa repo git
#
# Data router, tema, bahasa, dan template voucher milik VPS selalu dipertahankan.
set -Eeuo pipefail

BRANCH=main
REPO_URL="${REPO_URL:-https://github.com/rakabitornetwork/mikhmod.git}"
KEEP_BACKUPS=5

# File yang ditulis oleh aplikasi: versi VPS yang menang.
PRESERVE=(
  include/config.php include/theme.php include/lang.php include/quickbt.php
  voucher/template.php voucher/template-small.php voucher/template-thermal.php
  voucher/template-a4.php voucher/temp.php
)

info() { printf '%s\n' "==> $*"; }
die()  { printf '%s\n' "GAGAL: $*" >&2; exit 1; }

is_preserved() {
  local p
  for p in "${PRESERVE[@]}"; do [[ "$p" == "$1" ]] && return 0; done
  [[ "$1" == img/logo*.png ]]
}

# Git dijalankan sebagai pemilik folder supaya kepemilikan file tidak jadi root.
as_owner() {
  if [[ $EUID -eq 0 && "$OWNER" != root ]]; then
    runuser -u "$OWNER" -- env HOME="$OWNER_HOME" "$@"
  else
    "$@"
  fi
}
g() { as_owner git -C "$DIR" "$@"; }

# Isi .git bisa jadi milik root bila git pernah dijalankan dengan sudo; git pull
# lalu gagal dengan "insufficient permission for adding an object".
fix_git_owner() {
  if [[ $EUID -eq 0 ]]; then
    if [[ -n "$(find "$DIR/.git" ! -user "$OWNER" -print -quit)" ]]; then
      info "Memperbaiki kepemilikan .git menjadi $OWNER"
      chown -RhP "$OWNER:" "$DIR/.git"
    fi
  elif [[ -n "$(find "$DIR/.git" -type d ! -writable -print -quit)" ]]; then
    die "sebagian isi .git tidak bisa ditulis oleh $OWNER; jalankan dengan sudo supaya diperbaiki"
  fi
}

blob()       { g rev-parse -q --verify "$1:$2" 2>/dev/null || true; }
local_blob() { if [[ -f "$DIR/$1" ]]; then g hash-object -- "$1"; fi; }

backup() {
  local dest="$OWNER_HOME/mikhmon-backup" file old
  case "$dest/" in "$DIR"/*) die "folder cadangan $dest ada di dalam folder web";; esac
  mkdir -p "$dest"; chmod 700 "$dest"
  file="$dest/mikhmon-$(date +%Y%m%d-%H%M%S).tar.gz"
  (umask 077; tar -czf "$file" --exclude=./.git -C "$DIR" .)
  info "Cadangan: $file"
  # shellcheck disable=SC2012
  ls -1t "$dest"/mikhmon-*.tar.gz | tail -n +$((KEEP_BACKUPS + 1)) |
    while IFS= read -r old; do rm -f -- "$old"; done
}

ASIDE=""; KEPT=()
restore_kept() {
  local f
  for f in "${KEPT[@]}"; do
    mkdir -p "$(dirname "$DIR/$f")"
    cp -a --remove-destination -- "$ASIDE/$f" "$DIR/$f"
  done
  KEPT=()
  if [[ -n "$ASIDE" ]]; then rm -rf -- "$ASIDE"; ASIDE=""; fi
}
keep() {
  mkdir -p "$(dirname "$ASIDE/$1")"
  cp -a -- "$DIR/$1" "$ASIDE/$1"
  KEPT+=("$1")
}

init_repo() {
  [[ ! -e "$DIR/.git" ]] || die "folder ini sudah berupa repo git; jalankan tanpa --init"
  backup
  g init -q -b "$BRANCH"
  if ! { g remote add origin "$REPO_URL" && g fetch -q origin "$BRANCH"; }; then
    rm -rf -- "${DIR:?}/.git"
    die "tidak bisa mengambil $REPO_URL"
  fi
  g reset -q --mixed "origin/$BRANCH"
  g branch -q --set-upstream-to="origin/$BRANCH"
  local f
  while IFS= read -r -d '' f; do
    if is_preserved "$f" && [[ -f "$DIR/$f" ]]; then continue; fi
    g checkout -q -- "$f"
  done < <(g diff --name-only -z)
  info "Selesai. Versi: $(g log -1 --format='%h %s')"
}

update() {
  local check="$1" new old f incoming current base blocked=() reset=() changed=()
  [[ -e "$DIR/.git" ]] || die "folder ini belum berupa repo git; jalankan sekali: sudo ./deploy.sh --init"
  fix_git_owner
  [[ "$(g symbolic-ref -q --short HEAD)" == "$BRANCH" ]] || die "branch aktif bukan $BRANCH"
  g diff --cached --quiet || die "ada perubahan yang sudah di-'git add'; batalkan dulu dengan: git reset"

  info "Memeriksa GitHub"
  g fetch -q origin "$BRANCH" || die "tidak bisa menghubungi GitHub"
  old=$(g rev-parse HEAD); new=$(g rev-parse "origin/$BRANCH")
  if [[ "$old" == "$new" ]]; then info "Sudah versi terbaru: $(g log -1 --format='%h %s')"; return; fi
  g merge-base --is-ancestor "$old" "$new" || die "VPS punya commit yang tidak ada di GitHub; perlu digabung manual"

  info "Update tersedia:"
  g --no-pager log --no-merges --format='    %h %s' "$old..$new"
  while IFS= read -r -d '' f; do changed+=("$f"); done < <(g diff --name-only --no-renames -z "$old" "$new")

  for f in "${changed[@]}"; do
    current=$(dirname "$DIR/$f")
    if [[ -d "$current" ]] && ! as_owner test -w "$current"; then
      die "folder $current tidak bisa ditulis oleh $OWNER; VPS tidak diubah"
    fi
    incoming=$(blob "$new" "$f"); base=$(blob "$old" "$f"); current=$(local_blob "$f")
    if [[ "$f" == *.php && -n "$incoming" ]] && command -v php >/dev/null; then
      g show "$new:$f" | php -l >/dev/null 2>&1 || die "$f di GitHub punya error sintaks PHP; VPS tidak diubah"
    fi
    [[ -n "$current" ]] || continue
    if is_preserved "$f" && [[ "$current" != "$base" || -z "$incoming" ]]; then
      [[ "$current" == "$incoming" ]] || KEPT+=("$f")
      reset+=("$f")
    elif [[ "$current" == "$base" ]]; then
      continue
    elif [[ "$current" == "$incoming" ]]; then
      reset+=("$f")
    else
      blocked+=("$f")
    fi
  done
  if ((${#blocked[@]})); then
    printf '    %s\n' "${blocked[@]}" >&2
    die "file di atas diubah langsung di VPS dan juga berubah di GitHub; VPS tidak diubah"
  fi
  if ((${#KEPT[@]})); then
    info "Versi VPS dipertahankan (perubahan dari GitHub dilewati):"
    printf '    %s\n' "${KEPT[@]}"
  fi
  if [[ "$check" == 1 ]]; then KEPT=(); return; fi

  backup
  local kept=("${KEPT[@]}"); KEPT=()
  ASIDE=$(mktemp -d)
  for f in "${kept[@]}"; do keep "$f"; done
  for f in "${reset[@]}"; do
    if [[ -n "$(blob "$old" "$f")" ]]; then g checkout -q HEAD -- "$f"; else rm -f -- "$DIR/$f"; fi
  done
  g merge -q --ff-only "$new" || die "git merge gagal; pulihkan dari cadangan bila perlu"
  restore_kept
  info "Selesai. Versi: $(g log -1 --format='%h %s')"
}

main() {
  local mode="${1:-}"
  case "$mode" in ""|--check|--init) ;; *) die "pilihan tidak dikenal: $mode (pakai --check atau --init)";; esac
  command -v git >/dev/null || die "git belum terpasang"
  DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
  [[ -f "$DIR/admin.php" && -f "$DIR/include/readcfg.php" ]] || die "$DIR bukan folder Mikhmon"
  OWNER=$(stat -c %U "$DIR")
  OWNER_HOME=$(getent passwd "$OWNER" | cut -d: -f6)
  [[ -d "$OWNER_HOME" ]] || die "home milik user $OWNER tidak ditemukan"
  [[ $EUID -eq 0 || "$(id -un)" == "$OWNER" ]] || die "jalankan dengan sudo"
  trap restore_kept EXIT
  exec 9<"$DIR"; flock -n 9 || die "deploy lain sedang berjalan"
  case "$mode" in
    --init)  init_repo ;;
    --check) update 1 ;;
    *)       update 0 ;;
  esac
}

# Seluruh skrip sudah terbaca sebelum jalan, jadi aman walau file ini ikut ter-update.
main "$@"; exit
