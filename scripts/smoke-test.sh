#!/usr/bin/env bash
# Run after `docker compose build`. Uses isolated containers and synthetic
# loopback traffic; no Tailscale credentials or live turbine are required.
set -euo pipefail

repo_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
fixture_dir=$(mktemp -d "${TMPDIR:-/tmp}/wind-farm-smoke.XXXXXX")
artifact_dir=${SMOKE_ARTIFACT_DIR:-$(mktemp -d "${TMPDIR:-/tmp}/wind-farm-smoke-logs.XXXXXX")}
mkdir -p "$artifact_dir"
artifact_dir=$(cd -- "$artifact_dir" && pwd)
project_name="wind-farm-smoke-$$"
capture_pid=""
wireshark_id=""

compose() {
  OTSIM_TAILSCALE_AUTHKEY= docker compose --project-directory "$repo_dir" \
    --project-name "$project_name" -f "$fixture_dir/compose.json" "$@"
}

cleanup() {
  local status=$?
  trap - EXIT INT TERM
  set +e
  if [[ -f "$fixture_dir/compose.json" ]]; then
    compose ps -a > "$artifact_dir/containers.txt" 2>&1
    compose logs --no-color --timestamps > "$artifact_dir/containers.log" 2>&1
    if [[ -n "$wireshark_id" ]]; then
      docker top "$wireshark_id" -eo pid,stat,comm,args > "$artifact_dir/wireshark-processes.txt" 2>&1
    fi
    compose exec -T hmi cat /tmp/farm-smoke-hmi.log > "$artifact_dir/hmi.log" 2>&1
    compose cp wireshark:/tmp/farm-smoke.pcapng "$artifact_dir/capture.pcapng" >/dev/null 2>&1
    compose down --volumes --remove-orphans --timeout 5 > "$artifact_dir/cleanup.log" 2>&1
  fi
  if [[ -n "$capture_pid" ]]; then
    wait "$capture_pid" 2>/dev/null
  fi
  if [[ "$status" -ne 0 ]]; then
    printf '\nSmoke test failed. Container and HMI diagnostics:\n' >&2
    tail -n 100 "$artifact_dir/containers.log" "$artifact_dir/hmi.log" >&2 2>/dev/null
  fi
  rm -rf -- "$fixture_dir"
  printf 'Validation logs: %s\n' "$artifact_dir"
  exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

wait_for() {
  local description=$1 attempts=$2
  shift 2
  local attempt
  for ((attempt = 1; attempt <= attempts; attempt++)); do
    if "$@"; then
      printf 'PASS: %s\n' "$description"
      return 0
    fi
    sleep 2
  done
  printf 'FAIL: %s did not become ready\n' "$description" >&2
  return 1
}

command -v docker >/dev/null
command -v python3 >/dev/null
command -v curl >/dev/null
docker compose version

# Resolve paths using the real production Compose file, then generate a test
# copy. The source images keep their normal Compose build names while the test
# containers get a distinct project name. No existing farm is stopped or edited.
OTSIM_TAILSCALE_AUTHKEY= docker compose --project-directory "$repo_dir" \
  -f "$repo_dir/docker-compose.yml" config --format json > "$fixture_dir/source.json"
python3 - "$repo_dir" "$fixture_dir" "$project_name" <<'PY'
import json
import pathlib
import sys
import xml.etree.ElementTree as ET

repo, fixture = map(pathlib.Path, sys.argv[1:3])
project_name = sys.argv[3]
config = json.loads((fixture / "source.json").read_text())
source_project = config["name"]
assert set(config["services"]) == {"hmi", "wireshark"}, "Review new services before testing"
for name, service in config["services"].items():
    assert "build" in service, f"{name} must build from source"
    assert not service.get("image"), f"{name} must not depend on a prebuilt registry image"
    service["image"] = f"{source_project}-{name}"
    service.pop("build")
    service["pull_policy"] = "never"
    service.pop("container_name", None)
    service["restart"] = "no"

hmi = config["services"]["hmi"]
hmi["entrypoint"] = ["sleep", "infinity"]
hmi["command"] = []
hmi["environment"] = {"OTSIM_TAILSCALE_AUTHKEY": ""}
hmi["volumes"] = [mount for mount in hmi.get("volumes", [])
                  if mount["target"] not in {"/dev/net/tun", "/lib/modules"}]
hmi["volumes"].append({"type": "bind", "source": str(fixture / "hmi.xml"),
                       "target": "/tmp/farm-smoke.xml", "read_only": True})
# Ephemeral host ports avoid collisions when a developer already has a farm up.
hmi["ports"] = [{"target": port, "host_ip": "127.0.0.1", "protocol": "tcp"}
                for port in (1880, 8080)]
assert config["services"]["wireshark"]["network_mode"] == "service:hmi"
config["name"] = project_name
# `compose config` expands default network names using the source project. Let
# Compose regenerate them for the test project instead of sharing the farm's.
for network in config.get("networks", {}).values():
    assert not network.get("external"), "Smoke tests must not join external networks"
    network.pop("name", None)

# Keep the actual farm logic and dashboard. Only remove modules that contact a
# tailnet or turbine, and disable authentication in this isolated test instance.
tree = ET.parse(repo / "configs/ot-sim/hmi.xml")
root = tree.getroot()
for element in list(root):
    if element.tag in {"tailscale", "dnp3"}:
        root.remove(element)
cpu = root.find("cpu")
assert cpu is not None
for module in list(cpu.findall("module")):
    if module.get("name") in {"tailscale", "dnp3"}:
        cpu.remove(module)
assert {module.get("name") for module in cpu.findall("module")} == {"backplane", "node-red", "logic"}
for nodered in root.findall("node-red"):
    for auth in nodered.findall("authentication"):
        nodered.remove(auth)
tree.write(fixture / "hmi.xml", encoding="unicode")
(fixture / "compose.json").write_text(json.dumps(config, indent=2))
PY

compose up -d --no-build --pull never

compose exec -T hmi sh -ec '
  for program in ot-sim-cpu-module ot-sim-message-bus ot-sim-node-red-module \
    ot-sim-logic-module ot-sim-dnp3-module ot-sim-tailscale-module node-red tailscale tailscaled node; do
    command -v "$program" || exit 1
  done
' > "$artifact_dir/hmi-binaries.txt"
printf 'PASS: HMI runtime executables are installed\n'

compose exec -T wireshark sh -ec '
  for program in wireshark tshark dumpcap lxterminal x-terminal-emulator \
    tint2 htop tcpdump nano tmux vim; do
    command -v "$program" || exit 1
  done
  test -s /root/.config/openbox/menu.xml
  test -s /root/.config/tint2/tint2rc
' > "$artifact_dir/desktop-tools.txt"
printf 'PASS: Existing desktop menu, taskbar, and terminal tools are installed\n'

hmi_netns=$(compose exec -T hmi readlink /proc/self/ns/net)
wireshark_netns=$(compose exec -T wireshark readlink /proc/self/ns/net)
[[ -n "$hmi_netns" && "$hmi_netns" == "$wireshark_netns" ]]
printf 'PASS: Wireshark shares the HMI network namespace (%s)\n' "$hmi_netns"

wireshark_id=$(compose ps -q wireshark)
gui_ready() {
  # Qt may change the main thread's comm name. Check the executable rather than
  # a process display name, and reject zombie processes.
  compose exec -T wireshark python3 - <<'PY'
from pathlib import Path
import sys

expected = Path("/usr/bin/wireshark").resolve(strict=True)
for process in Path("/proc").iterdir():
    if not process.name.isdigit():
        continue
    try:
        if (process / "exe").resolve(strict=True) != expected:
            continue
        state = (process / "stat").read_text().rsplit(")", 1)[1].split()[0]
        if state != "Z":
            sys.exit(0)
    except (FileNotFoundError, PermissionError, ProcessLookupError):
        continue
sys.exit(1)
PY
}
wait_for 'Wireshark GUI process' 45 gui_ready
# Catch a process that appears briefly and exits because X11 was not ready.
sleep 3
gui_ready
docker top "$wireshark_id" -eo pid,stat,comm,args > "$artifact_dir/wireshark-processes.txt"

novnc_address=$(compose port hmi 8080)
novnc_ready() {
  curl --fail --silent --max-time 5 "http://$novnc_address/vnc.html" \
    > "$artifact_dir/novnc.html"
}
wait_for 'noVNC browser page' 30 novnc_ready

compose exec -T wireshark dumpcap -D > "$artifact_dir/interfaces.txt" 2>&1
compose exec -T wireshark dumpcap -i lo -p -f 'udp port 54321' \
  -a duration:6 -w /tmp/farm-smoke.pcapng > "$artifact_dir/dumpcap.log" 2>&1 &
capture_pid=$!
capture_ready() {
  compose exec -T wireshark test -s /tmp/farm-smoke.pcapng 2>/dev/null
}
wait_for 'loopback capture opened' 3 capture_ready
compose exec -T hmi node - <<'JS'
const socket = require("node:dgram").createSocket("udp4");
socket.send("wind-farm-capture-smoke", 54321, "127.0.0.1", (error) => {
  socket.close();
  if (error) throw error;
});
JS
wait "$capture_pid"
capture_pid=""
compose exec -T wireshark tshark -r /tmp/farm-smoke.pcapng \
  -Y 'udp.dstport == 54321' -T fields -e udp.payload > "$artifact_dir/captured-payloads.txt"
python3 - "$artifact_dir/captured-payloads.txt" <<'PY'
import pathlib
import sys
payloads = pathlib.Path(sys.argv[1]).read_text().replace(":", "").splitlines()
assert b"wind-farm-capture-smoke".hex() in payloads, "Synthetic HMI packet was not captured"
PY
printf 'PASS: Sidecar captured a real loopback packet sent by the HMI\n'

# Start the genuine CPU, message bus, farm logic, and Node-RED processes, with
# external connectivity removed from the temporary XML above.
compose exec -d hmi sh -ec \
  'exec ot-sim-cpu-module /tmp/farm-smoke.xml > /tmp/farm-smoke-hmi.log 2>&1'
hmi_address=$(compose port hmi 1880)
dashboard_ready() {
  curl --fail --silent --location --max-time 5 "http://$hmi_address/ui/" \
    > "$artifact_dir/dashboard.html"
}
wait_for 'farm Node-RED dashboard' 60 dashboard_ready

logic_ready() {
  compose exec -T hmi node - > "$artifact_dir/hmi-api.json" 2> "$artifact_dir/hmi-api-wait.log" <<'JS'
const http = require("node:http");
const assert = require("node:assert/strict");
function read(path) {
  return new Promise((resolve, reject) => {
    const request = http.get("http://127.0.0.1:9101/api/v1/" + path, (response) => {
      let body = "";
      response.setEncoding("utf8");
      response.on("data", (chunk) => { body += chunk; });
      response.on("error", reject);
      response.on("end", () => {
        try {
          assert.equal(response.statusCode, 200);
          resolve(JSON.parse(body));
        } catch (error) { reject(error); }
      });
    });
    request.setTimeout(2000, () => request.destroy(new Error("CPU API timed out")));
    request.on("error", reject);
  });
}
(async () => {
  const modules = await read("modules");
  for (const name of ["backplane", "node-red", "logic"]) {
    assert.equal(modules[name], "enabled");
  }
  const point = await read("query/wtg-total-farm.mw-output");
  assert.equal(point.value, 0);
  console.log(JSON.stringify({ modules, farm_power: point }, null, 2));
})().catch((error) => { console.error(error.message); process.exitCode = 1; });
JS
}
wait_for 'farm logic publishes through the message bus' 30 logic_ready
gui_ready
printf 'PASS: All farm source-build smoke tests passed\n'
