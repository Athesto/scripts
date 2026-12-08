#!/usr/bin/env bash
set -euo pipefail

PORT="${PORT:-8000}"
BIND_ADDRESS="${BIND_ADDRESS:-0.0.0.0}"

html_encode() {
    local s="$1"
    s="${s//&/&amp;}"
    s="${s//</&lt;}"
    s="${s//>/&gt;}"
    s="${s//\"/&quot;}"
    s="${s//\'/&#39;}"
    printf '%s' "$s"
}

url_encode() {
    local LC_ALL=C
    local s="$1" i ch out=""
    for ((i = 0; i < ${#s}; i++)); do
        ch="${s:i:1}"
        case "$ch" in
            [a-zA-Z0-9.~_-]) out+="$ch" ;;
            *) printf -v ch '%%%02X' "'$ch"; out+="$ch" ;;
        esac
    done
    printf '%s' "$out"
}

url_decode() {
    local s="${1//\\/\\\\}"
    printf '%b' "${s//%/\\x}"
}

format_kib() {
    local bytes=$1
    local tenths=$(( (bytes * 10 + 512) / 1024 ))
    printf '%d.%d KiB' "$((tenths / 10))" "$((tenths % 10))"
}

resolve_dir() {
    (cd -P -- "$1" 2>/dev/null && pwd -P)
}

get_directory_page() {
    local dir="$1" req_path="$2"
    local title
    title="$(html_encode "$req_path")"

    local -a dirs=() files=()
    local entry name
    shopt -s nullglob dotglob
    for entry in "$dir"/*; do
        [[ -L $entry ]] && continue
        name="${entry##*/}"
        [[ $name == "." || $name == ".." ]] && continue
        if [[ -d $entry ]]; then
            dirs+=("$entry")
        elif [[ -f $entry ]]; then
            files+=("$entry")
        fi
    done
    shopt -u nullglob dotglob

    local rows="" total_bytes=0 count=0
    if [[ $req_path != "/" ]]; then
        rows+=$'<tr><td><a href="../">../</a></td><td></td><td></td></tr>\n'
    fi

    local item size_bytes mtime modified size_text enc_name href
    for item in "${dirs[@]}" "${files[@]}"; do
        name="${item##*/}"
        enc_name="$(html_encode "$name")"
        href="$(url_encode "$name")"
        read -r size_bytes mtime <<< "$(stat -c '%s %Y' -- "$item" 2>/dev/null || stat -f '%z %m' -- "$item" 2>/dev/null || printf '0 0')"
        printf -v modified '%(%Y-%m-%d %H:%M)T' "$mtime"

        if [[ -d $item ]]; then
            enc_name+="/"
            href+="/"
            size_text="&mdash;"
        else
            total_bytes=$((total_bytes + size_bytes))
            size_text="$(format_kib "$size_bytes")"
        fi

        rows+="<tr><td><a href=\"./${href}\">${enc_name}</a></td><td>${modified}</td><td>${size_text}</td></tr>"$'\n'
        count=$((count + 1))
    done

    local total_kib
    total_kib="$(format_kib "$total_bytes")"

    cat <<EOF
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Index of ${title}</title>
<style>
  :root {
    color-scheme: light dark;
    --canvas: light-dark(#fff, #151515);
    --panel: light-dark(#fff, #1b1b1b);
    --header: light-dark(#f4f6f9, #242424);
    --line: light-dark(#ddd, #444);
    --muted: light-dark(#555, #b5b5b5);
    --accent: light-dark(#16468b, #9ec5ff);
  }
  body { max-width: 68rem; margin: 2rem auto; padding: 0 1rem; background: var(--canvas); font: .9375rem/1.5 system-ui; }
  h1 { margin: 0 0 .25rem; font-size: 1.5rem; overflow-wrap: anywhere; }
  p { margin: 0 0 1.25rem; color: var(--muted); }
  footer { margin-top: 1.5rem; color: var(--muted); font-size: .875rem; }
  table { width: 100%; border: 1px solid var(--line); border-radius: .625rem; border-spacing: 0; overflow: hidden; background: var(--panel); }
  th, td { padding: .55rem .85rem; text-align: left; }
  th { background: var(--header); font-weight: 600; }
  td { border-top: 1px solid var(--line); }
  tbody tr:hover, tbody tr:focus-within { background: var(--header); }
  td:first-child { overflow-wrap: anywhere; }
  th:nth-child(n+2), td:nth-child(n+2) { width: 1%; white-space: nowrap; }
  td:not(:first-child) { color: var(--muted); font-variant-numeric: tabular-nums; }
  th:last-child, td:last-child { text-align: right; }
  a { color: var(--accent); text-decoration: none; font-weight: 600; }
  a:hover, a:focus-visible { text-decoration: underline; }
  td a::before { content: ""; display: inline-block; width: .6rem; height: .75rem; margin-right: .6rem; border: 1px solid var(--muted); border-radius: .125rem; vertical-align: -.07em; }
  td a[href$="/"]::before { width: .75rem; height: .55rem; background: var(--accent); border-color: var(--accent); }
  @media (max-width: 34rem) { th, td { padding: .5rem .4rem; } }
</style>
</head>
<body>
<h1>Index of ${title}</h1>
<p>${count} entries &middot; ${total_kib} in files</p>
<table>
<thead><tr><th scope="col">Name</th><th scope="col">Last modified</th><th scope="col">Size</th></tr></thead>
<tbody>
${rows}</tbody>
</table>
<footer>Directory listing inspired by <a href="https://github.com/lorenzos/Minixed">Minixed</a>.</footer>
</body>
</html>
EOF
}

send_response() {
    local status="$1" ctype="$2" extra_headers="$3" body="$4"
    local LC_ALL=C
    local len=${#body}
    printf 'HTTP/1.1 %s\r\nContent-Type: %s\r\nContent-Length: %s\r\n%sConnection: close\r\n\r\n' \
        "$status" "$ctype" "$len" "$extra_headers"
    [[ ${method:-GET} == GET ]] && printf '%s' "$body"
}

if [[ ${1:-} == --request ]]; then
    IFS= read -r request_line || exit 0
    request_line="${request_line%$'\r'}"
    read -r method raw_target version _ <<< "$request_line"

    while IFS= read -r -t 2 line; do
        [[ -z $line || $line == $'\r' ]] && break
    done

    if [[ ( $method != GET && $method != HEAD ) || $raw_target != /* || ( $version != HTTP/1.1 && $version != HTTP/1.0 ) ]]; then
        send_response "404 Not Found" "text/plain; charset=utf-8" "" $'File not found.\n'
        exit 0
    fi

    raw_path="${raw_target%%\?*}"
    query=""
    [[ $raw_target == *\?* ]] && query="${raw_target#*\?}"

    current="$ROOT_DIR"
    encoded_path=""
    valid=1

    if [[ $raw_path != "/" ]]; then
        trimmed="${raw_path#/}"
        trimmed="${trimmed%/}"
        IFS='/' read -r -a segments <<< "$trimmed"
        for seg in "${segments[@]}"; do
            part="$(url_decode "$seg")"
            if [[ ! -d $current || -z $part || $part == "." || $part == ".." || $part == */* ]]; then
                valid=0
                break
            fi
            candidate="${current}/${part}"
            if [[ ! -e $candidate || -L $candidate ]]; then
                valid=0
                break
            fi
            current="$candidate"
            encoded_path+="/$(url_encode "$part")"
        done
    fi

    if [[ $valid -eq 1 && -d $current ]]; then
        if [[ $raw_path != */ ]]; then
            location="${encoded_path}/"
            [[ -n $query ]] && location+="?${query}"
            send_response "301 Moved Permanently" "text/plain; charset=utf-8" "Location: ${location}"$'\r\n' ""
            exit 0
        fi
        if [[ -f "${current}/index.html" && ! -L "${current}/index.html" && -r "${current}/index.html" ]]; then
            current="${current}/index.html"
        else
            decoded_path="$(url_decode "$raw_path")"
            page="$(get_directory_page "$current" "$decoded_path")"
            send_response "200 OK" "text/html; charset=utf-8" "" "$page"
            exit 0
        fi
    elif [[ $raw_path == */ ]]; then
        valid=0
    fi

    if [[ $valid -eq 1 && -f $current && ! -L $current && -r $current ]]; then
        case "$current" in
            *.html) ctype="text/html; charset=utf-8" ;;
            *.css)  ctype="text/css; charset=utf-8" ;;
            *.js)   ctype="text/javascript; charset=utf-8" ;;
            *.json) ctype="application/json" ;;
            *.txt|*.log|*.sh|*.md|*.conf) ctype="text/plain; charset=utf-8" ;;
            *.png)  ctype="image/png" ;;
            *.jpg)  ctype="image/jpeg" ;;
            *.svg)  ctype="image/svg+xml" ;;
            *)      ctype="application/octet-stream" ;;
        esac
        len="$(stat -c '%s' -- "$current" 2>/dev/null || stat -f '%z' -- "$current")"
        printf 'HTTP/1.1 200 OK\r\nContent-Type: %s\r\nContent-Length: %s\r\nConnection: close\r\n\r\n' \
            "$ctype" "$len"
        [[ $method == GET ]] && cat -- "$current"
    else
        send_response "404 Not Found" "text/plain; charset=utf-8" "" $'File not found.\n'
    fi
    exit 0
fi

case "$0" in
    */*) SCRIPT_PATH="$(resolve_dir "${0%/*}")/${0##*/}" ;;
    *)   SCRIPT_PATH="${PWD}/${0}" ;;
esac
ROOT_DIR="$(resolve_dir "${1:-.}")"
export SCRIPT_PATH ROOT_DIR

printf 'Serving %s on %s:%s (Ctrl+C to stop)\n' "$ROOT_DIR" "$BIND_ADDRESS" "$PORT"

if command -v socat >/dev/null 2>&1; then
    # shellcheck disable=SC2016
    exec socat "TCP-LISTEN:${PORT},bind=${BIND_ADDRESS},reuseaddr,fork" \
        'SYSTEM:bash "$SCRIPT_PATH" --request'
elif command -v ncat >/dev/null 2>&1; then
    # shellcheck disable=SC2016
    exec ncat -lk "$BIND_ADDRESS" "$PORT" --sh-exec 'bash "$SCRIPT_PATH" --request'
elif command -v nc >/dev/null 2>&1; then
    nc_ver="$(nc --version 2>&1 || true)"
    if [[ $nc_ver == *Ncat* ]]; then
        # shellcheck disable=SC2016
        exec nc -lk "$BIND_ADDRESS" "$PORT" --sh-exec 'bash "$SCRIPT_PATH" --request'
    fi

    nc_help="$(nc -h 2>&1 || true)"
    nc_cmd=(nc)
    [[ $nc_help == *"-N"* ]] && nc_cmd+=(-N)
    [[ $nc_help == *"-q "* || $nc_help == *"[-q"* ]] && nc_cmd+=(-q 0)

    if [[ "$(uname -s)" == "Darwin" ]]; then
        nc_cmd+=(-l "$PORT")
    else
        nc_cmd+=(-l -p "$PORT")
    fi

    fifo="$(mktemp -u "${TMPDIR:-/tmp}/server-sh.XXXXXX")"
    mkfifo "$fifo"
    trap 'rm -f "$fifo"; exit 0' INT TERM
    trap 'rm -f "$fifo"' EXIT

    while true; do
        # shellcheck disable=SC2094
        bash "$SCRIPT_PATH" --request < "$fifo" | "${nc_cmd[@]}" > "$fifo" || true
    done
else
    printf 'Error: no se encontró socat, ncat ni nc en este sistema.\n' >&2
    exit 1
fi
