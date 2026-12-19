#!/bin/zsh
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: sudo ./scripts/add-test-queue.sh [--ip HOST[:PORT] | --scan] [--dry-run]

Creates the side-by-side CUPS queue 4BARCODE_4B_2054N_Open.

Options:
  --ip HOST[:PORT]  Use a network printer at HOST (an IPv4 address or host
                    name) through a raw socket. PORT defaults to 9100.
                    Without --ip or --scan, the printer is discovered over
                    USB.
  --scan            Find TSPL printers on the local network with
                    find-network-printers.sh, then choose one.
  --dry-run         Print the commands without running them. Does not need
                    sudo.
  -h, --help        Show this help.
EOF
}

network_target=""
scan=false
dry_run=false
while [[ $# -gt 0 ]]; do
  case "$1" in
    --ip)
      [[ $# -ge 2 && -n "$2" ]] || { echo "--ip needs HOST[:PORT]" >&2; usage >&2; exit 2; }
      network_target="$2"
      shift 2
      ;;
    --scan)
      scan=true
      shift
      ;;
    --dry-run)
      dry_run=true
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

if [[ "$scan" == true && -n "$network_target" ]]; then
  echo "Use either --ip or --scan, not both." >&2
  exit 2
fi

if [[ "$dry_run" == false && $EUID -ne 0 ]]; then
  echo "Run with sudo: sudo ./scripts/add-test-queue.sh" >&2
  exit 1
fi

queue_name="4BARCODE_4B_2054N_Open"
ppd_path="/Library/Printers/PPDs/Contents/Resources/4B-2054N-open.ppd"
filter_path="/usr/libexec/cups/filter/rasterto4barcode-tspl"

[[ -f "$ppd_path" ]] || { echo "Install the driver first: sudo ./scripts/install.sh" >&2; exit 1; }
[[ -x "$filter_path" ]] || { echo "Native filter is not installed at $filter_path" >&2; exit 1; }

if [[ "$scan" == true ]]; then
  repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
  echo "Scanning the local network for TSPL printers..." >&2
  scan_output="$("$repo_dir/scripts/find-network-printers.sh" --tsv)"
  # TSPL printers first, then devices that did not reply. Some network
  # modules accept print jobs but never send replies, so a missing reply does
  # not rule a device out. Bonjour-advertised printers are never offered.
  found=()
  unverified=()
  while IFS=$'\t' read -r address row_status detail; do
    case "$row_status" in
      tspl) found+=("$address"$'\t'"TSPL printer (replied: $detail)") ;;
      no-reply) unverified+=("$address"$'\t'"no reply, unverified") ;;
    esac
  done <<< "$scan_output"
  found+=("${unverified[@]}")
  if (( ${#found} == 0 )); then
    echo "No candidate printer was found on the local network." >&2
    echo "If you know the printer's address, use: --ip HOST[:PORT]" >&2
    exit 1
  fi
  echo "Candidate printers:" >&2
  for (( n = 1; n <= ${#found}; ++n )); do
    IFS=$'\t' read -r address detail <<< "${found[$n]}"
    printf '  %d) %-15s  %s\n' $n "$address" "$detail" >&2
  done
  [[ -r /dev/tty ]] || { echo "No terminal to choose from. Use --ip HOST instead." >&2; exit 1; }
  printf 'Choose a printer [1-%d]: ' ${#found} >&2
  read -r choice < /dev/tty
  if [[ ! "$choice" =~ '^[0-9]+$' ]] || (( choice < 1 || choice > ${#found} )); then
    echo "Invalid choice: $choice" >&2
    exit 2
  fi
  network_target="${found[$choice]%%$'\t'*}"
fi

if [[ -n "$network_target" ]]; then
  host="${network_target%%:*}"
  port="9100"
  if [[ "$network_target" == *:* ]]; then
    port="${network_target#*:}"
  fi
  # Accept only IPv4 addresses and DNS host names, so the value is safe to
  # place in a device URI.
  if [[ ! "$host" =~ '^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$' ]]; then
    echo "Invalid host: $host (use an IPv4 address or host name)" >&2
    exit 2
  fi
  if [[ ! "$port" =~ '^[0-9]{1,5}$' ]] || (( port < 1 || port > 65535 )); then
    echo "Invalid port: $port" >&2
    exit 2
  fi
  if ! nc -z -G 3 "$host" "$port" >/dev/null 2>&1; then
    echo "No printer answered at $host:$port. Check that the printer is on the" >&2
    echo "same network and that its raw printing port is enabled." >&2
    exit 1
  fi
  device_uri="socket://$host:$port"
else
  device_uri="$(lpinfo -v | awk '$1 == "direct" && $2 ~ /^usb:\/\/4BARCODE\/4B-2054N/ { print $2; exit }')"
  if [[ -z "$device_uri" ]]; then
    echo "4B-2054N was not found over USB. Check its power and cable." >&2
    echo "For a Wi-Fi or Ethernet printer, use: --ip HOST[:PORT]" >&2
    exit 1
  fi
fi

queue_exists=false
if lpstat -p "$queue_name" >/dev/null 2>&1; then
  queue_exists=true
fi

if [[ "$dry_run" == true ]]; then
  if [[ "$queue_exists" == true ]]; then
    echo "# $queue_name already exists. These commands update it."
  fi
  echo "lpadmin -p $queue_name -E -v $device_uri -P $ppd_path"
  echo "cupsenable $queue_name"
  echo "cupsaccept $queue_name"
  exit 0
fi

lpadmin -p "$queue_name" -E -v "$device_uri" -P "$ppd_path"
cupsenable "$queue_name"
cupsaccept "$queue_name"

if [[ "$queue_exists" == true ]]; then
  echo "Updated queue: $queue_name ($device_uri)"
else
  echo "Created side-by-side queue: $queue_name ($device_uri)"
fi
echo "Other printer queues were not changed."
echo "Print one test label to '$queue_name' before using it for production."
