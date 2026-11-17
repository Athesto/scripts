#!/usr/bin/env bash
set -euo pipefail

#------------------------------------------------------------------------------
# METADATA
#------------------------------------------------------------------------------

PROGRAM=$(basename "$0")
DEFAULT_ARG='--help'
OUTPUT_DIR='descargas'
VERSION='0.3.0'

HELP=$(cat <<EOF
Uso: ./${PROGRAM} URL_COMPLETA [pdf|ppt|videos|all]
     ./${PROGRAM} --help

Descarga los archivos G1 a G8 del curso.
Si omites el tipo, se detecta desde la URL del archivo.

Ejemplos:
  ./${PROGRAM} https://servidor/curso/PDF/G2.pdf
  ./${PROGRAM} https://servidor/curso/PDF/G2.pdf ppt
  ./${PROGRAM} https://servidor/curso/VIDEOS/G2.mp4 all
EOF
)

#------------------------------------------------------------------------------
# MAIN
#------------------------------------------------------------------------------

main() {
  [[ "${1:-$DEFAULT_ARG}" == --help ]] &&
    printf '%s\n' "$HELP" && return 0

  [[ "${1:-}" == --version ]] &&
    printf '%s %s\n' "$PROGRAM" "$VERSION" && return 0

  if [[ $# -gt 2 ]]; then
    printf '%s\n' "$HELP" >&2
    return 1
  fi

  local input_url="${1%%[?#]*}"
  local requested_type base_url detected_type=''
  local file_pattern='^(.+)/(PDF|PPT|VIDEOS)/G[0-9]+\.(pdf|pptx|mp4|webm)$'

  requested_type=$(printf '%s' "${2:-auto}" | tr '[:upper:]' '[:lower:]')
  base_url="${input_url%/}"

  if [[ "$input_url" =~ $file_pattern ]]; then
    base_url="${BASH_REMATCH[1]}"
    detected_type=$(printf '%s' "${BASH_REMATCH[2]}" | tr '[:upper:]' '[:lower:]')
  fi

  if [[ "$requested_type" == 'auto' ]]; then
    if [[ -z "$detected_type" ]]; then
      printf 'Indica pdf, ppt, videos o all como segundo argumento.\n' >&2
      return 1
    fi
    requested_type="$detected_type"
  fi

  case "$requested_type" in
    pdf)    download_group "$base_url" pdf PDF pdf ;;
    ppt)    download_group "$base_url" ppt PPT pdf ;;
    videos) download_group "$base_url" videos VIDEOS mp4 ;;
    all)
      download_group "$base_url" pdf PDF pdf
      download_group "$base_url" ppt PPT pdf
      download_group "$base_url" videos VIDEOS mp4
      ;;
    *)
      printf 'Tipo no válido: %s\n\n%s\n' "$requested_type" "$HELP" >&2
      return 1
      ;;
  esac
}

#------------------------------------------------------------------------------
# FUNCTIONS
#------------------------------------------------------------------------------

download_group() {
  local base_url="$1"
  local type="$2"
  local folder="$3"
  local extension="$4"
  local destination="${OUTPUT_DIR}"
  local number filename url output partial

  mkdir -p "$destination"

  for number in {1..8}; do
    filename="G${number}.${extension}"
    url="${base_url}/${folder}/${filename}"
    output="${destination}/${type}_${filename}"

    if [[ -s "$output" ]]; then
      printf 'Ya existe: %s\n' "$output"
      continue
    fi

    partial=$(mktemp "${output}.part.XXXXXX")
    printf 'Descargando: %s\n' "$url"

    if curl --fail --location --retry 3 \
      --silent --show-error --output "$partial" "$url"; then
      mv -f "$partial" "$output"
      printf 'Guardado: %s\n' "$output"
    else
      rm -f "$partial"
      printf 'No se pudo descargar: %s\n' "$url" >&2
    fi
  done
}

# -----------------------------------------------------------------------------
# ENTRYPOINT
# -----------------------------------------------------------------------------

main "$@"

