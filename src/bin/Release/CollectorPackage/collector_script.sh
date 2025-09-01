#!/bin/bash

# -----------------------------
# Setup Logging
# -----------------------------
OUTPUT_DIR="./output"
LOG_FILE="$OUTPUT_DIR/output.log"
mkdir -p "$OUTPUT_DIR"
: > "$LOG_FILE"  # clear previous log

log_info()  { echo "[INFO]  $(date '+%F %T') - $*" | tee -a "$LOG_FILE"; }
log_warn()  { echo "[WARN]  $(date '+%F %T') - $*" | tee -a "$LOG_FILE"; }
log_error() { echo "[ERROR] $(date '+%F %T') - $*" | tee -a "$LOG_FILE" >&2; }

# Trap errors
trap 'log_error "Script failed unexpectedly at line $LINENO. See $LOG_FILE for details."; exit 1' ERR
set -o errtrace
set -o pipefail

# Ensure the script runs with sudo/root privileges
if [ "$EUID" -ne 0 ]; then
    log_info "This script needs root privileges. Re-running with sudo..."
    exec sudo "$0" "$@"
fi

log_info "Running as root..."

# -----------------------------
# Setup bundled jq and crictl binaries
# -----------------------------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN_DIR="$SCRIPT_DIR/bin"
# Extract crictl binaries for amd64 and arm64 into BIN_DIR

tar -zxvf "$BIN_DIR/crictl-v1.33.0-linux-amd64.tar.gz" -C "$BIN_DIR"
mv "$BIN_DIR/crictl" "$BIN_DIR/crictl-amd64"

tar -zxvf "$BIN_DIR/crictl-v1.33.0-linux-arm64.tar.gz" -C "$BIN_DIR"
mv "$BIN_DIR/crictl" "$BIN_DIR/crictl-arm64"

ARCH=$(uname -m)
case "$ARCH" in
    x86_64)   ARCH_ALIAS="amd64" ;;
    aarch64)  ARCH_ALIAS="arm64" ;;
    *) log_error "Unsupported architecture: $ARCH"; exit 1 ;;
esac

# ---- Setup jq ----
if [[ ! -x "$BIN_DIR/jq-linux-$ARCH_ALIAS" ]]; then
    log_error "jq binary for $ARCH_ALIAS not found in $BIN_DIR"; exit 1
fi
ln -sf "$BIN_DIR/jq-linux-$ARCH_ALIAS" "$BIN_DIR/jq"
log_info "jq setup complete"

# ---- Setup crictl ----
if [[ ! -x "$BIN_DIR/crictl-$ARCH_ALIAS" ]]; then
    log_error "crictl binary for $ARCH_ALIAS not found in $BIN_DIR"; exit 1
fi
ln -sf "$BIN_DIR/crictl-$ARCH_ALIAS" "$BIN_DIR/crictl"
log_info "crictl setup complete"

export PATH="$BIN_DIR:$PATH"

# ---- Verify ----
if command -v jq &>/dev/null; then
    log_info "Using jq: $(jq --version)"
else
    log_warn "jq not found or failed to execute"
fi

if command -v crictl &>/dev/null; then
    log_info "Using crictl: $(crictl --version 2>&1)"
else
    log_warn "crictl not found or failed to execute"
fi

# ---- Helper to safely run commands ----
get_cmd_output() {
    cmd="$1"
    output=$(eval "$cmd" 2>/dev/null)
    if [ $? -ne 0 ]; then
        log_warn "Command failed: $cmd"
    fi
    echo "$output" | tr -d '\n'
}

# -----------------------------
# Server basic info
# -----------------------------
log_info "Collecting server information..."
SERVER_NAME=$(get_cmd_output "hostname")
SERVER_FQDN=$(get_cmd_output "hostname -f")
HOSTNAME_UNAME=$(get_cmd_output "uname -n")
IP_ADDRESSES=$(ip route get 1 | awk '{print $7; exit}')
OS_TYPE=$(get_cmd_output "uname -o")
OS_NAME=$(get_cmd_output "uname -s")
OS_VERSION=$(grep -oP '(?<=^PRETTY_NAME=).+' /etc/os-release | tr -d '"')
KERNEL_VERSION=$(get_cmd_output "uname -r")
MEMORY=$(free -h | awk '/^Mem:/{print $2}')
CPU_CORES=$(nproc --all)
CPU_METADATA=$(lscpu | grep -E 'Model name|Architecture' | awk -F: '{gsub(/^[ \t]+/, "", $2); print $1": "$2}' | paste -sd "," -)
CPU_USAGE_PERCENT=$(top -bn1 | grep "Cpu(s)" | awk '{print 100 - $8}' | awk '{printf "%.2f%%", $1}')
MEMORY_USAGE_PERCENT=$(free | awk '/Mem/ {printf("%.2f%%", $3/$2 * 100)}')
DISK_COUNT=$(lsblk -d | grep disk | wc -l)
DISK_NAMES=$(lsblk -d -o NAME,TYPE | grep disk | awk '{print $1}' | paste -sd "," -)

log_info "Server information collected"

# -----------------------------
# Container runtimes
# -----------------------------
log_info "Detecting container runtimes..."
IS_CONTAINER_HOST="false"
RUNTIME1=""; RUNTIME1_VER=""; RUNTIME2=""; RUNTIME2_VER=""; RUNTIME3=""; RUNTIME3_VER=""
declare -A runtimes

[ -S /run/containerd/containerd.sock ] && runtimes["containerd"]=$(containerd --version 2>/dev/null | awk '{print $3}')
[ -S /var/run/docker.sock ] && runtimes["docker"]=$(docker --version 2>/dev/null | awk '{print $3}' | tr -d ',')
[ -S /var/run/crio/crio.sock ] && runtimes["cri-o"]=$(crio --version 2>/dev/null | awk '{print $3}')

if [ ${#runtimes[@]} -gt 0 ]; then
    IS_CONTAINER_HOST="true"
    keys=("${!runtimes[@]}")
    RUNTIME1="${keys[0]}"; RUNTIME1_VER="${runtimes[$RUNTIME1]}"
    [ ${#runtimes[@]} -gt 1 ] && { RUNTIME2="${keys[1]}"; RUNTIME2_VER="${runtimes[$RUNTIME2]}"; }
    [ ${#runtimes[@]} -gt 2 ] && { RUNTIME3="${keys[2]}"; RUNTIME3_VER="${runtimes[$RUNTIME3]}"; }
fi
log_info "Container runtimes detection complete"

# -----------------------------
# Containers & Pods count
# -----------------------------
CONTAINERS_COUNT=$(crictl ps 2>/dev/null | tail -n +2 | wc -l)
PODS_COUNT=$(crictl pods 2>/dev/null | tail -n +2 | wc -l)
log_info "Containers: $CONTAINERS_COUNT, Pods: $PODS_COUNT"

# -----------------------------
# Kubernetes info
# -----------------------------
IS_K8S_NODE="false"; NODE_TYPE=""; K8S_CLUSTER_CA_HASH=""; K8S_CLUSTER_NAME=""; K8S_VERSION=""
if pgrep kubelet >/dev/null 2>&1; then
    IS_K8S_NODE="true"
    K8S_VERSION=$(kubelet --version 2>/dev/null | awk '{print $2}')
    # Determine node type
    if pgrep -fl kube-apiserver >/dev/null 2>&1; then
        NODE_TYPE="system"
    else
        NODE_TYPE="user"
    fi
    if [ -f /etc/kubernetes/kubelet.conf ]; then
        # Extract CA data, decode from base64, hash with sha256
        CA_DATA=$(grep "certificate-authority-data:" /etc/kubernetes/kubelet.conf | awk '{print $2}')
        if [ -n "$CA_DATA" ]; then
            K8S_CLUSTER_CA_HASH=$(echo "$CA_DATA" | base64 -d 2>/dev/null | sha256sum | awk '{print $1}')
        fi

        K8S_CLUSTER_NAME=$(awk '
        /^clusters:/ { in_clusters=1; next }   # start capturing after clusters:
        in_clusters && /^contexts:/ { in_clusters=0 }  # stop at next top-level key
        in_clusters && /name:/ { print $2 }
        ' /etc/kubernetes/kubelet.conf)
    fi
fi
log_info "Kubernetes info collected: node=$IS_K8S_NODE, type=$NODE_TYPE, version=$K8S_VERSION"

# -----------------------------
# Container Inventory
# -----------------------------
log_info "Collecting container inventory..."
declare -A CONTAINER_JSON
CONTAINER_IDS=$(crictl ps -a -q 2>/dev/null)

for CID in $CONTAINER_IDS; do
    CINFO=$(crictl inspect "$CID" 2>/dev/null)
    if [ -z "$CINFO" ]; then
        log_warn "Failed to inspect container $CID"
        continue
    fi
    CONTAINER_NAME=$(echo "$CINFO" | jq -r '.info.config.metadata.name')
    IMAGE_ID=$(echo "$CINFO" | jq -r '.status.image.image')
    POD_ID=$(echo "$CINFO" | jq -r '.info.sandboxID')
    RUNTIME=$(echo "$CINFO" | jq -r '.info.runtimeType // "unknown"')
    # ENTRYPOINT=$(echo "$CINFO" | jq -r '.status.config.command[0] // ""')
    # COMMAND=$(echo "$CINFO" | jq -r '.status.config.args | join(" ")')
    # ENV_VARS=$(echo "$CINFO" | jq -r '.info.config.envs | map("\(.key)=\(.value)") | join(",")')
    # ENV_VARS=$(echo "$CINFO" | jq -r '.info.runtimeSpec.process.env')
    ENV_VARS=$(echo "$CINFO" | jq -r '[ (.info.config.envs // [])[], (.info.runtimeSpec.process.env // [])[] ]
    | map(if type == "object" then "\(.key)=\(.value)" else . end)
    | join(",")')
    CPU_LIMIT=$(echo "$CINFO" | jq -r '(.status.resources.linux.cpuQuota|tonumber) / (.status.resources.linux.cpuPeriod|tonumber)')
    MEM_LIMIT=$(echo "$CINFO" | jq -r '(.status.resources.linux.memoryLimitInBytes|tonumber) / (1024*1024)')
    # RESTART_POLICY=$(echo "$CINFO" | jq -r '.status.config.restartPolicy // "unknown"')
    # NETWORK_MODE=$(echo "$CINFO" | jq -r '.status.config.linux.networkNamespace // "unknown"')
    RUNNING_AS_ROOT=$(echo "$CINFO" | jq -r '.info.config.linux.security_context.run_as_user // "root"')
    # LABELS=$(echo "$CINFO" | jq -c '.status.labels')
    LABELS=$(echo "$CINFO" | jq -c '.info.config.labels')
    NAMESPACE=$(echo "$CINFO" | jq -r '.status.labels["io.kubernetes.pod.namespace"] // "unknown"')

    PINFO=$(crictl inspectp "$POD_ID")
    HOST_SERVER=$(hostname)
    # HOST_PORT_MAPPING=$(echo "$PINFO" | jq -c '.status.network.portMappings // []')
    RESTART_POLICY=$(echo "$PINFO"   | jq -r '
    .status.annotations["kubectl.kubernetes.io/last-applied-configuration"]?
    | if type == "string"
      then (fromjson.spec.restartPolicy // "")
      else (.spec.restartPolicy // "")
      end
  ' \
  | awk '{print tolower($0)}')

    NETWORK_MODE=$(echo "$PINFO" | jq -r '.status.linux.namespaces.options.network // "unknown"')
    # Check if pod belongs to a StatefulSet (label present)
    IS_STATEFUL=$(echo "$PINFO" | jq -r 'if .info.config.labels["statefulset.kubernetes.io/pod-name"] then true else false end')


    IINFO=$(crictl inspecti "$IMAGE_ID")
    # IMAGE_NAME=$(echo "$IINFO" | jq -r '.status.repoTags[0] // "unknown" | split(":")[0]')
    # IMAGE_TAG=$(echo "$IINFO" | jq -r 'if .status.repoTags[0] then (split(":")[1] // "unknown") else "unknown" end')
    IMAGE_NAME=$(echo "$IINFO" | jq -r '(.status.repoTags[0] // "") | if . != "" then split(":")[0] else "unknown" end')
    IMAGE_TAG=$(echo "$IINFO" | jq -r ' (.status.repoTags[0] // "") | if . != "" then (if (split(":") | length) > 1 then split(":")[1] else "unknown" end)   else "unknown"   end')
    ENTRYPOINT=$(echo "$IINFO" | jq -r '.info.imageSpec.history[]?.created_by' \
    | grep -E '^ENTRYPOINT' \
    | sed -E 's/^ENTRYPOINT\s*//' \
    | tail -n1 || true)
[ -z "$ENTRYPOINT" ] && ENTRYPOINT=""

CMD=$(echo "$IINFO" | jq -r '.info.imageSpec.history[]?.created_by' \
    | grep -E '^CMD' \
    | sed -E 's/^CMD\s*//' \
    | tail -n1 || true)
[ -z "$CMD" ] && CMD=""
    # EXPOSED_PORTS=$(echo "$IINFO" | jq -c '.config.exposedPorts // []')
    # VOLUME_MOUNTS=$(echo "$IINFO" | jq -c '.config.volumes // []')
#     HOST_PORT_MAPPING=$(echo "$CINFO" | jq -c '
#   .status.annotations["io.kubernetes.container.ports"]
#   | fromjson
#   | map(
#       if has("hostPort") and .hostPort != null
#       then "\(.containerPort):\(.hostPort)"
#       else "\(.containerPort):"
#       end
#     )
# ')
# EXPOSED_PORTS=$(echo "$CINFO" | jq -c '
#   .status.annotations["io.kubernetes.container.ports"]
#   | fromjson
#   | map(.containerPort)
# ')

# exposed_ports must be JSON array
EXPOSED_PORTS=$(echo "$CINFO" | jq -c '
  .status.annotations["io.kubernetes.container.ports"]
  | (if . then fromjson else [] end)
  | map(.containerPort)
')

# host_port_mapping must be JSON array
HOST_PORT_MAPPING=$(echo "$CINFO" | jq -c '
  .status.annotations["io.kubernetes.container.ports"]
  | (if . then fromjson else [] end)
  | map(
      if has("hostPort") and .hostPort != null
      then {"\(.containerPort)": "\(.hostPort)"}
      else {"\(.containerPort)": null}
      end
    )
')

    CONTAINER_JSON["$CID"]=$(jq -n \
        --arg name "$CONTAINER_NAME" \
        --arg image_id "$IMAGE_ID" \
        --arg image_name "$IMAGE_NAME" \
        --arg image_tag "$IMAGE_TAG" \
        --arg host_server "$HOST_SERVER" \
        --arg runtime "$RUNTIME" \
        --arg cpu_limit "$CPU_LIMIT" \
        --arg mem_limit "$MEM_LIMIT" \
        --arg running_as_root "$RUNNING_AS_ROOT" \
        --arg env_vars "$ENV_VARS" \
        --arg entrypoint "$ENTRYPOINT" \
        --arg command "$CMD" \
        --argjson labels "$LABELS" \
        --argjson exposed_ports "$EXPOSED_PORTS" \
        --argjson host_port_mapping "$HOST_PORT_MAPPING" \
        --arg restart_policy "$RESTART_POLICY" \
        --arg network_mode "$NETWORK_MODE" \
        --arg namespace "$NAMESPACE" \
        --argjson is_stateful "$IS_STATEFUL" \
        '{
            container_name: $name,
            image_id: $image_id,
            image_name: $image_name,
            image_tag: $image_tag,
            host_server: $host_server,
            runtime: $runtime,
            cpu_limit: $cpu_limit,
            memory_limit_mb: $mem_limit,
            running_as_root: $running_as_root,
            env_vars: $env_vars,
            entrypoint: $entrypoint,
            command: $command,
            labels: $labels,
            exposed_ports: $exposed_ports,
            host_port_mapping: $host_port_mapping,
            restart_policy: $restart_policy,
            network_mode: $network_mode,
            namespace: $namespace,
            is_stateful: $is_stateful,
        }'
    )
done
log_info "Container inventory collection complete"
CONTAINER_INVENTORY=$(jq -n 'reduce inputs as $item ({}; . + $item)' \
    <<< "$(for k in "${!CONTAINER_JSON[@]}"; do
        echo "{\"$k\": ${CONTAINER_JSON[$k]}}"
    done)")

# -----------------------------
# Cluster Inventory
# -----------------------------
log_info "Collecting cluster inventory..."
# Get unique namespaces from container inventory
NAMESPACES=$(echo "$CONTAINER_INVENTORY" | jq -r '.[].namespace' | sort -u | jq -R . | jq -s .)

# Get unique image:tag pairs from crictl
IMAGES=$(crictl images -o json | jq -r '.images[] | "\(.repoTags[])"' 2>/dev/null \
    | sort -u | jq -R . | jq -s .)

# Build cluster inventory JSON
CLUSTER_INVENTORY=$(jq -n \
  --argjson namespaces "$NAMESPACES" \
  --argjson images "$IMAGES" \
  '{
      namespaces: $namespaces,
      images: $images
  }')

log_info "Cluster inventory collection complete"

# -----------------------------
# Merge & Save JSON
# -----------------------------
FINAL_JSON=$(jq -n \
--arg server_name "$SERVER_NAME" \
--arg fqdn "$SERVER_FQDN" \
--arg hostname_uname "$HOSTNAME_UNAME" \
--arg ip "$IP_ADDRESSES" \
--arg os_type "$OS_TYPE" \
--arg os_name "$OS_NAME" \
--arg os_version "$OS_VERSION" \
--arg kernel "$KERNEL_VERSION" \
--arg memory "$MEMORY" \
--arg cpu_cores "$CPU_CORES" \
--arg cpu_meta "$CPU_METADATA" \
--arg cpu_usage "$CPU_USAGE_PERCENT" \
--arg mem_usage "$MEMORY_USAGE_PERCENT" \
--arg disk_count "$DISK_COUNT" \
--arg disk_names "$DISK_NAMES" \
--arg is_container_host "$IS_CONTAINER_HOST" \
--arg runtime1 "$RUNTIME1" \
--arg runtime1ver "$RUNTIME1_VER" \
--arg runtime2 "$RUNTIME2" \
--arg runtime2ver "$RUNTIME2_VER" \
--arg runtime3 "$RUNTIME3" \
--arg runtime3ver "$RUNTIME3_VER" \
--arg containers_count "$CONTAINERS_COUNT" \
--arg pods_count "$PODS_COUNT" \
--arg is_k8s_node "$IS_K8S_NODE" \
--arg node_type "$NODE_TYPE" \
--arg ca_hash "$K8S_CLUSTER_CA_HASH" \
--arg cluster_name "$K8S_CLUSTER_NAME" \
--arg k8s_version "$K8S_VERSION" \
--argjson container_inventory "$CONTAINER_INVENTORY" \
--argjson cluster_inventory "$CLUSTER_INVENTORY" \
'{
    server_inventory: {
        server_name: $server_name,
        fqdn: $fqdn,
        hostname_uname: $hostname_uname,
        ip_address: $ip,
        os_type: $os_type,
        os_name: $os_name,
        os_version: $os_version,
        kernel_version: $kernel,
        memory: $memory,
        cpu_cores: $cpu_cores,
        cpu_metadata: $cpu_meta,
        cpu_usage_percent: $cpu_usage,
        memory_usage_percent: $mem_usage,
        disk_count: $disk_count,
        disk_names: $disk_names,
        is_container_host: $is_container_host,
        container_runtime1: $runtime1,
        container_runtime1_version: $runtime1ver,
        container_runtime2: $runtime2,
        container_runtime2_version: $runtime2ver,
        container_runtime3: $runtime3,
        container_runtime3_version: $runtime3ver,
        containers_count: $containers_count,
        pods_count: $pods_count,
        is_k8s_node: $is_k8s_node,
        node_type: $node_type,
        kubernetes_version: $k8s_version,
        k8s_cluster: {
            "ca.crt": $ca_hash,
            cluster_name: $cluster_name
        }
    },
    container_inventory: $container_inventory,
    cluster_inventory: $cluster_inventory,
}'
)
# -----------------------------
# Save output into collector_output folder
# -----------------------------
OUTPUT_FILE="$OUTPUT_DIR/Result_${SERVER_NAME}.json"
echo "$FINAL_JSON" > "$OUTPUT_FILE" && log_info "Inventory saved to $OUTPUT_FILE"


# --------------------------------
# Remove the crictl binaries
# --------------------------------
rm -f "$BIN_DIR/crictl"
rm -f "$BIN_DIR/crictl-amd64"
rm -f "$BIN_DIR/crictl-arm64"
