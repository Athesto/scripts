#!/usr/bin/env bash

if [[ ${1:-} == --request ]]; then
    while IFS= read -r line; do
        [[ -z $line || $line == $'\r' ]] && break
    done

    body='Hola desde Bash'
    printf 'HTTP/1.1 200 OK\r\n'
    printf 'Content-Type: text/plain; charset=utf-8\r\n'
    printf 'Content-Length: %s\r\n' "${#body}"
    printf 'Connection: close\r\n\r\n'
    printf '%s' "$body"
    exit
fi

exec socat 'TCP-LISTEN:8000,bind=127.0.0.1,reuseaddr,fork' \
    'EXEC:bash servidor.sh --request'