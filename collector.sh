#!/usr/bin/env bash

CONTAINER="rapid7-nginx-h2-vendor"
INTERVAL=1
SESSION=$(date -u +%Y%m%dT%H%M%SZ)
OUTPUT="./telemetry/${SESSION}"

mkdir -p "$OUTPUT"

timestamp() {
    date -u +"%Y-%m-%dT%H:%M:%S.%3NZ"
}

collect_processes() {
    while true; do
        docker top "$CONTAINER" -eo pid,ppid,user,stat,pcpu,pmem,rss,args |
            jq -Rc \
                --arg ts "$(timestamp)" \
                --arg session "$SESSION" \
                '{
                    timestamp: $ts,
                    session: $session,
                    source: "processes",
                    data: .
                }'

        sleep "$INTERVAL"
    done
}

collect_nginx_logs() {
    docker logs --follow --timestamps --tail 0 "$CONTAINER" 2>&1 |
        jq -Rc --arg session "$SESSION" '
            capture("^(?<timestamp>\\S+) (?<message>.*)$") |
            . + {
                session: $session,
                source: "nginx_logs"
            }'
}

collect_connections() {
    while true; do
        local pid
        pid=$(docker inspect -f '{{.State.Pid}}' "$CONTAINER")

        nsenter -t "$pid" -n ss -Htinp |
            jq -Rsc \
                --arg ts "$(timestamp)" \
                --arg session "$SESSION" \
                '{
                    timestamp: $ts,
                    session: $session,
                    source: "connections",
                    data: .
                }'

        sleep "$INTERVAL"
    done
}

collect_container_stats() {
    while true; do
        docker stats --no-stream --format '{{json .}}' "$CONTAINER" |
            jq -c \
                --arg ts "$(timestamp)" \
                --arg session "$SESSION" \
                '{
                    timestamp: $ts,
                    session: $session,
                    source: "container_stats",
                    data: .
                }'

        sleep "$INTERVAL"
    done
}

stop_collectors() {
    trap - INT TERM

    for pid in $(jobs -pr); do
        kill -- "-$pid" 2>/dev/null
    done

    wait 2>/dev/null

    echo "Captura finalizada: $OUTPUT"
    exit 0
}

set -m

trap stop_collectors INT TERM

collect_processes > "$OUTPUT/processes.jsonl" &
collect_nginx_logs > "$OUTPUT/nginx_logs.jsonl" &
collect_connections > "$OUTPUT/connections.jsonl" &
collect_container_stats > "$OUTPUT/container_stats.jsonl" &

echo "Contenedor: $CONTAINER"
echo "Sesión: $SESSION"
echo "Directorio: $OUTPUT"
echo "Recolectores activos. Ctrl+C para finalizar."

wait

