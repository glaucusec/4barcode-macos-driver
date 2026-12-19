#!/bin/zsh
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: ./scripts/find-network-printers.sh [--port PORT] [--no-query] [--tsv | --json]

Finds TSPL label printers on this Mac's local IPv4 network. Does not need sudo.

How it works:
  1. Checks every address on the local subnet for an open raw printing port.
  2. Skips printers that announce themselves with Bonjour (_pdl-datastream).
     The 4B-2054N does not, and sending a TSPL query to another make of
     printer can make it print the query as text.
  3. Sends the TSPL identity query (~!T) to the remaining devices. A device
     that replies is reported as a TSPL printer.

Options:
  --port PORT  Raw printing port to check. Default: 9100.
  --no-query   Do not send ~!T. Only list the devices with the port open.
  --tsv        Print one line per device: ADDRESS<TAB>STATUS<TAB>DETAIL.
  --json       Print a JSON array of {"address","status","detail"} objects.
  -h, --help   Show this help.

STATUS is one of:
  tspl        Replied to ~!T. DETAIL is the reply.
  advertised  Announces itself with Bonjour. DETAIL is its name. Not queried.
  no-reply    Port open, but no reply to ~!T (or --no-query was given).

Only subnets of up to 1024 addresses are scanned. Exit status is 0 when the
scan ran, even if it found nothing, and non-zero on an error.
EOF
}

port=9100
query=true
format=text
while [[ $# -gt 0 ]]; do
  case "$1" in
    --port)
      [[ $# -ge 2 ]] || { echo "--port needs a value" >&2; exit 2; }
      port="$2"; shift 2 ;;
    --no-query) query=false; shift ;;
    --tsv) format=tsv; shift ;;
    --json) format=json; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

if [[ ! "$port" =~ '^[0-9]{1,5}$' ]] || (( port < 1 || port > 65535 )); then
  echo "Invalid port: $port" >&2
  exit 2
fi

ip_to_int() {
  local -a parts
  parts=("${(@s:.:)1}")
  echo $(( (parts[1] << 24) | (parts[2] << 16) | (parts[3] << 8) | parts[4] ))
}

int_to_ip() {
  echo "$(( ($1 >> 24) & 255 )).$(( ($1 >> 16) & 255 )).$(( ($1 >> 8) & 255 )).$(( $1 & 255 ))"
}

interface="$(route -n get default 2>/dev/null | awk '$1 == "interface:" { print $2; exit }')"
[[ -n "$interface" ]] || { echo "No default network interface found." >&2; exit 1; }
own_ip="$(ipconfig getifaddr "$interface" 2>/dev/null || true)"
mask="$(ipconfig getoption "$interface" subnet_mask 2>/dev/null || true)"
ipv4='^([0-9]{1,3}\.){3}[0-9]{1,3}$'
if [[ ! "$own_ip" =~ $ipv4 || ! "$mask" =~ $ipv4 ]]; then
  echo "No IPv4 address found on $interface." >&2
  exit 1
fi

own_int=$(ip_to_int "$own_ip")
mask_int=$(ip_to_int "$mask")
network_int=$(( own_int & mask_int ))
size=$(( (~mask_int & 0xffffffff) + 1 ))
if (( size > 1024 )); then
  echo "The subnet on $interface has $size addresses. Only subnets of up to" >&2
  echo "1024 addresses are scanned. Use add-test-queue.sh --ip instead." >&2
  exit 1
fi
if (( size < 4 )); then
  echo "The subnet on $interface is too small to scan." >&2
  exit 1
fi

work_dir="$(mktemp -d -t 4barcode-scan)"
trap 'rm -rf "$work_dir"' EXIT

# Collect Bonjour-advertised raw printers while the port scan runs.
(
  ippfind _pdl-datastream._tcp -T 3 --exec echo '{service_hostname}|{service_name}' \; 2>/dev/null |
    while IFS='|' read -r host name; do
      dscacheutil -q host -a name "$host" 2>/dev/null |
        awk -v name="$name" '$1 == "ip_address:" { print $2 "\t" name }'
    done > "$work_dir/advertised"
) &
bonjour_pid=$!

for (( i = network_int + 1; i < network_int + size - 1; ++i )); do
  (( i == own_int )) && continue
  int_to_ip $i
done > "$work_dir/hosts"

xargs -P 64 -I{} sh -c 'nc -z -G 1 "$1" "$2" >/dev/null 2>&1 && echo "$1"' _ {} "$port" \
  < "$work_dir/hosts" | sort -t . -k 1,1n -k 2,2n -k 3,3n -k 4,4n > "$work_dir/open" || true

wait $bonjour_pid || true

typeset -A advertised
while IFS=$'\t' read -r address name; do
  [[ -n "$address" ]] && advertised[$address]="$name"
done < "$work_dir/advertised"

to_query=()
while read -r address; do
  [[ -n "$address" && -z "${advertised[$address]:-}" ]] && to_query+=("$address")
done < "$work_dir/open"

typeset -A replies
if [[ "$query" == true && ${#to_query} -gt 0 ]]; then
  printf '%s\n' "${to_query[@]}" |
    xargs -P 32 -I{} sh -c '
      reply="$( (printf "~!T\r\n"; sleep 2) | nc -G 2 -w 3 "$1" "$2" 2>/dev/null |
                head -c 200 | tr -d "\r\n" | tr -cd "[:print:]")"
      [ -n "$reply" ] && printf "%s\t%s\n" "$1" "$reply"
    ' _ {} "$port" > "$work_dir/replies" || true
  while IFS=$'\t' read -r address reply; do
    [[ -n "$address" ]] && replies[$address]="$reply"
  done < "$work_dir/replies"
fi

json_escape() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  printf '%s' "$s"
}

rows=()
while read -r address; do
  [[ -n "$address" ]] || continue
  if [[ -n "${advertised[$address]:-}" ]]; then
    rows+=("$address"$'\t'"advertised"$'\t'"${advertised[$address]}")
  elif [[ -n "${replies[$address]:-}" ]]; then
    rows+=("$address"$'\t'"tspl"$'\t'"${replies[$address]}")
  else
    rows+=("$address"$'\t'"no-reply"$'\t'"")
  fi
done < "$work_dir/open"

case "$format" in
  tsv)
    (( ${#rows} > 0 )) && printf '%s\n' "${rows[@]}"
    ;;
  json)
    printf '['
    sep=""
    for row in "${rows[@]}"; do
      IFS=$'\t' read -r address row_status detail <<< "$row"
      printf '%s{"address":"%s","status":"%s","detail":"%s"}' "$sep" \
        "$address" "$row_status" "$(json_escape "$detail")"
      sep=","
    done
    printf ']\n'
    ;;
  text)
    echo "Scanned $size addresses on $interface for port $port."
    if (( ${#rows} == 0 )); then
      echo "No devices with port $port open were found."
      exit 0
    fi
    for row in "${rows[@]}"; do
      IFS=$'\t' read -r address row_status detail <<< "$row"
      case "$row_status" in
        tspl) printf '  %-15s  TSPL printer (replied: %s)\n' "$address" "$detail" ;;
        advertised) printf '  %-15s  other printer, not queried (%s)\n' "$address" "$detail" ;;
        *) printf '  %-15s  port open, no TSPL reply\n' "$address" ;;
      esac
    done
    ;;
esac
