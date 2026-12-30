#!/bin/sh
# Чистит папку локального кэша GitLab Runner. Описание переменных в README.md.
set -u

: "${CHECK_PATH:=/data}"
: "${CACHE_MAX_SIZE:=20G}"
: "${CACHE_MAX_DAYS:=7}"
: "${LOW_FREE_SPACE:=10G}"
: "${EXPECTED_FREE_SPACE:=20G}"
: "${CHECK_INTERVAL:=60}"
: "${DRY_RUN:=1}"

MIN_AGE=3600 # файлы моложе часа не трогаем: их может писать джоба

log() { echo "$(date '+%F %T') $*"; }
die() { log "ОШИБКА: $*"; exit 1; }

number() { # имя значение
  case $2 in ''|*[!0-9]*) die "$1: нужно целое число, получено '$2'" ;; esac
}
number CACHE_MAX_SIZE "${CACHE_MAX_SIZE%G}"
number LOW_FREE_SPACE "${LOW_FREE_SPACE%G}"
number EXPECTED_FREE_SPACE "${EXPECTED_FREE_SPACE%G}"
number CACHE_MAX_DAYS "$CACHE_MAX_DAYS"
number CHECK_INTERVAL "$CHECK_INTERVAL"

GIB=1073741824
max_size=$((${CACHE_MAX_SIZE%G} * GIB))
low=$((${LOW_FREE_SPACE%G} * GIB))
expected=$((${EXPECTED_FREE_SPACE%G} * GIB))
max_age=$((CACHE_MAX_DAYS * 86400))

[ "$expected" -ge "$low" ] || die "EXPECTED_FREE_SPACE меньше LOW_FREE_SPACE"
[ "$CHECK_INTERVAL" -gt 0 ] || die "CHECK_INTERVAL должен быть больше 0"
[ -d "$CHECK_PATH" ] || die "нет папки $CHECK_PATH"
[ "$(cd "$CHECK_PATH" && pwd -P)" != / ] || die "CHECK_PATH не может быть /"

free_bytes() {
  # shellcheck disable=SC2046
  set -- $(stat -f -c '%a %S' "$CHECK_PATH")
  echo $(($1 * $2))
}

clean_cache() {
  now=$(date +%s)
  avail=$(free_bytes)
  goal=0
  [ "$avail" -lt "$low" ] && goal=$expected

  # "mtime размер путь", сначала самые старые
  find "$CHECK_PATH" -type f -exec stat -c '%Y %s %n' {} + | sort -n > "$list"
  total=$(awk '{ s += $2 } END { printf "%.0f", s }' "$list")

  while read -r mtime size path; do
    age=$((now - mtime))
    [ "$age" -ge "$MIN_AGE" ] || break
    if [ "$age" -ge "$max_age" ]; then why="старше $CACHE_MAX_DAYS дн."
    elif [ "$total" -gt "$max_size" ]; then why="кэш больше $CACHE_MAX_SIZE"
    elif [ "$avail" -lt "$goal" ]; then why="мало места на диске"
    else break
    fi

    if [ "$DRY_RUN" = 0 ]; then
      rm -f -- "$path" || continue
      log "удалён $path ($((size / 1048576)) МиБ, $why)"
    else
      log "[dry-run] удалил бы $path ($((size / 1048576)) МиБ, $why)"
    fi
    total=$((total - size))
    avail=$((avail + size))
  done < "$list"

  if [ "$DRY_RUN" = 0 ]; then
    find "$CHECK_PATH" -mindepth 1 -type d -empty -mmin +60 -delete
  fi
}

list=$(mktemp)
log "старт: $CHECK_PATH, предел $CACHE_MAX_SIZE / $CACHE_MAX_DAYS дн., DRY_RUN=$DRY_RUN"

while :; do
  clean_cache
  # в dry-run список не меняется, поэтому повторяем его только раз в час
  if [ "$DRY_RUN" = 0 ]; then sleep "$CHECK_INTERVAL"; else sleep 3600; fi
done
