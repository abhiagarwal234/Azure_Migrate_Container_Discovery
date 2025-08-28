#!/bin/bash

# Ensure the script runs with sudo/root privileges
if [ "$EUID" -ne 0 ]; then
    echo "[INFO] This script needs root privileges. Re-running with sudo..."
    exec sudo "$0" "$@"
fi

echo "[INFO] Running as root..."

# ==============================
# Server Inventory Script - Part 1
# ==============================

OUTPUT_FILE="server_inventory.json"

# # ---- Install jq if not available ----
# if ! command -v jq &>/dev/null; then
#     echo "[INFO] Installing jq..."
#     if command -v apt &>/dev/null; then
#         apt update && apt install -y jq
#     elif command -v yum &>/dev/null; then
#         yum install -y epel-release && yum install -y jq
#     elif command -v dnf &>/dev/null; then
#         dnf install -y jq
#     else
#         echo "[ERROR] Package manager not found. Install jq manually."
#         exit 1
#     fi
# fi

# # ---- Install crictl if not available ----
# if ! command -v crictl &>/dev/null; then
#     echo "[INFO] Installing crictl..."
#     CRICTL_VERSION="v1.30.0"
#     ARCH=$(uname -m)
#     case "$ARCH" in
#         x86_64) ARCH="amd64" ;;
#         aarch64) ARCH="arm64" ;;
#     esac
#     curl -L https://github.com/kubernetes-sigs/cri-tools/releases/download/${CRICTL_VERSION}/crictl-${CRICTL_VERSION}-linux-${ARCH}.tar.gz -o /tmp/crictl.tar.gz
#     tar zxvf /tmp/crictl.tar.gz -C /usr/bin
#     rm -f /tmp/crictl.tar.gz
# fi

# # Path to bundled binaries (relative to script location)
# SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# BIN_DIR="$SCRIPT_DIR/bin"

# # ---- Setup jq ----
# if ! command -v jq &>/dev/null; then
#     echo "[INFO] Using bundled jq..."
#     ARCH=$(uname -m)
#     case "$ARCH" in
#         x86_64)   JQ_BIN="$BIN_DIR/jq" ;;
#         aarch64)  JQ_BIN="$BIN_DIR/jq-arm64" ;;
#         *) echo "[ERROR] Unsupported architecture: $ARCH" ; exit 1 ;;
#     esac

#     if [[ -f "$JQ_BIN" ]]; then
#         ln -sf "$JQ_BIN" /usr/local/bin/jq
#     else
#         echo "[ERROR] jq binary for $ARCH not found in $BIN_DIR"
#         exit 1
#     fi
# fi

# # ---- Setup crictl ----
# if ! command -v crictl &>/dev/null; then
#     echo "[INFO] Using bundled crictl..."
#     ARCH=$(uname -m)
#     case "$ARCH" in
#         x86_64)   CRI_BIN="$BIN_DIR/crictl-amd64" ;;
#         aarch64)  CRI_BIN="$BIN_DIR/crictl-arm64" ;;
#         *) echo "[ERROR] Unsupported architecture: $ARCH" ; exit 1 ;;
#     esac

#     if [[ -f "$CRI_BIN" ]]; then
#         ln -sf "$CRI_BIN" /usr/local/bin/crictl
#     else
#         echo "[ERROR] crictl binary for $ARCH not found in $BIN_DIR"
#         exit 1
#     fi
# fi



# -------------------------------------
# Setup bundled jq and crictl binaries
# -------------------------------------

# Path to bundled binaries (relative to script location)
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN_DIR="$SCRIPT_DIR/bin"

# Detect architecture
ARCH=$(uname -m)
case "$ARCH" in
    x86_64)   ARCH_ALIAS="amd64" ;;
    aarch64)  ARCH_ALIAS="arm64" ;;
    *)
        echo "[ERROR] Unsupported architecture: $ARCH"
        exit 1
        ;;
esac

# ---- Setup jq ----
if [[ ! -x "$BIN_DIR/jq-$ARCH_ALIAS" ]]; then
    echo "[ERROR] jq binary for $ARCH_ALIAS not found in $BIN_DIR"
    exit 1
fi
ln -sf "$BIN_DIR/jq-$ARCH_ALIAS" "$BIN_DIR/jq"

# ---- Setup crictl ----
if [[ ! -x "$BIN_DIR/crictl-$ARCH_ALIAS" ]]; then
    echo "[ERROR] crictl binary for $ARCH_ALIAS not found in $BIN_DIR"
    exit 1
fi
ln -sf "$BIN_DIR/crictl-$ARCH_ALIAS" "$BIN_DIR/crictl"

# ---- Export PATH ----
export PATH="$BIN_DIR:$PATH"

# ---- Verify ----
echo "[INFO] Using jq: $(command -v jq) ($(jq --version))"
echo "[INFO] Using crictl: $(command -v crictl) (version: $(crictl --version 2>&1))"


# ---- Helper to safely run commands ----
get_cmd_output() {
    cmd="$1"
    eval "$cmd" 2>/dev/null | tr -d '\n'
}

# -----------------------------
# Server basic info
# -----------------------------
SERVER_NAME=$(get_cmd_output "hostname")
SERVER_FQDN=$(get_cmd_output "hostname -f")
HOSTNAME_UNAME=$(get_cmd_output "uname -n")
# IP_ADDRESSES=$(ip -4 addr show | grep -oP '(?<=inet\s)\d+(\.\d+){3}' | paste -sd "," -)
IP_ADDRESSES=$(ip route get 1 | awk '{print $7; exit}')
OS_TYPE=$(get_cmd_output "uname -o")
OS_NAME=$(get_cmd_output "uname -s")
OS_VERSION=$(grep -oP '(?<=^PRETTY_NAME=).+' /etc/os-release | tr -d '"' )
KERNEL_VERSION=$(get_cmd_output "uname -r")

# Memory and CPU
MEMORY=$(free -h | awk '/^Mem:/{print $2}')
CPU_CORES=$(nproc --all)
CPU_METADATA=$(lscpu | grep -E 'Model name|Architecture' | awk -F: '{gsub(/^[ \t]+/, "", $2); print $1": "$2}' | paste -sd "," -)

# ---- CPU and Memory Usage (percentages) ----
CPU_USAGE_PERCENT=$(top -bn1 | grep "Cpu(s)" | awk '{print 100 - $8}' | awk '{printf "%.2f%%", $1}')
MEMORY_USAGE_PERCENT=$(free | awk '/Mem/ {printf("%.2f%%", $3/$2 * 100)}')

# Disks
DISK_COUNT=$(lsblk -d | grep disk | wc -l)
DISK_NAMES=$(lsblk -d -o NAME,TYPE | grep disk | awk '{print $1}' | paste -sd "," -)

# -----------------------------
# Container runtimes (up to 3)
# -----------------------------
IS_CONTAINER_HOST="false"
RUNTIME1=""; RUNTIME1_VER=""
RUNTIME2=""; RUNTIME2_VER=""
RUNTIME3=""; RUNTIME3_VER=""

declare -A runtimes

if [ -S /run/containerd/containerd.sock ]; then
    runtimes["containerd"]=$(containerd --version 2>/dev/null | awk '{print $3}')
fi
if [ -S /var/run/docker.sock ]; then
    runtimes["docker"]=$(docker --version 2>/dev/null | awk '{print $3}' | tr -d ',')
fi
if [ -S /var/run/crio/crio.sock ]; then
    runtimes["cri-o"]=$(crio --version 2>/dev/null | awk '{print $3}')
fi

if [ ${#runtimes[@]} -gt 0 ]; then
    IS_CONTAINER_HOST="true"
    keys=("${!runtimes[@]}")

    RUNTIME1="${keys[0]}"
    RUNTIME1_VER="${runtimes[$RUNTIME1]}"

    if [ ${#runtimes[@]} -gt 1 ]; then
        RUNTIME2="${keys[1]}"
        RUNTIME2_VER="${runtimes[$RUNTIME2]}"
    fi

    if [ ${#runtimes[@]} -gt 2 ]; then
        RUNTIME3="${keys[2]}"
        RUNTIME3_VER="${runtimes[$RUNTIME3]}"
    fi
fi

# Containers count
CONTAINERS_COUNT=$(crictl ps 2>/dev/null | wc -l)
CONTAINERS_COUNT=$((CONTAINERS_COUNT-1)) # adjust for header line
if [[ $CONTAINERS_COUNT -lt 0 ]]; then
    CONTAINERS_COUNT=0
fi
# -----------------------------

# Pods count
PODS_COUNT=$(crictl pods 2>/dev/null | wc -l)
PODS_COUNT=$((PODS_COUNT-1)) # adjust for header line


# -----------------------------
# Kubernetes info
# -----------------------------
IS_K8S_NODE="false"
NODE_TYPE=""
K8S_CLUSTER_CA_HASH=""
K8S_CLUSTER_NAME=""
K8S_VERSION=""

if pgrep kubelet >/dev/null 2>&1; then
    IS_K8S_NODE="true"

     # Capture kubelet (Kubernetes) version
    K8S_VERSION=$(kubelet --version 2>/dev/null | awk '{print $2}')

    # Determine node type
    if pgrep -fl kube-apiserver >/dev/null 2>&1; then
        NODE_TYPE="system"
    else
        NODE_TYPE="user"
    fi

    # Extract from kubelet.conf
    if [ -f /etc/kubernetes/kubelet.conf ]; then
        # Extract CA data, decode from base64, hash with sha256
        CA_DATA=$(grep "certificate-authority-data:" /etc/kubernetes/kubelet.conf | awk '{print $2}')
        if [ -n "$CA_DATA" ]; then
            K8S_CLUSTER_CA_HASH=$(echo "$CA_DATA" | base64 -d 2>/dev/null | sha256sum | awk '{print $1}')
        fi


        # Extract the cluster name that belongs to the "clusters:" section.
        # We look for 'clusters:' then scan until the next top-level key and print the first 'name:' we see.
        K8S_CLUSTER_NAME=$(awk '
        /^clusters:/ { in_clusters=1; next }   # start capturing after clusters:
        in_clusters && /^contexts:/ { in_clusters=0 }  # stop at next top-level key
        in_clusters && /name:/ { print $2 }
        ' /etc/kubernetes/kubelet.conf)    
    fi
fi

# -----------------------------
# Container Inventory
# -----------------------------
declare -A CONTAINER_JSON
CONTAINER_IDS=$(crictl ps -a -q)

for CID in $CONTAINER_IDS; do
    CINFO=$(crictl inspect "$CID")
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
    | tail -n1)
[ -z "$ENTRYPOINT" ] && ENTRYPOINT=""

CMD=$(echo "$IINFO" | jq -r '.info.imageSpec.history[]?.created_by' \
    | grep -E '^CMD' \
    | sed -E 's/^CMD\s*//' \
    | tail -n1)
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

CONTAINER_INVENTORY=$(jq -n 'reduce inputs as $item ({}; . + $item)' \
    <<< "$(for k in "${!CONTAINER_JSON[@]}"; do
        echo "{\"$k\": ${CONTAINER_JSON[$k]}}"
    done)")

# # -----------------------------
# # Cluster Inventory (Namespaces + Images)
# # -----------------------------

# # Get unique namespaces from container inventory
# NAMESPACES=$(echo "$CONTAINER_INVENTORY" | jq -r '.[].namespace' | sort -u | jq -R . | jq -s .)

# # Get all image IDs from crictl (remove sha256: prefix)
# IMAGES=$(crictl images -q | sed 's/^sha256://g' | sort -u | jq -R . | jq -s .)

# # Build cluster inventory JSON
# CLUSTER_INVENTORY=$(jq -n \
#   --argjson namespaces "$NAMESPACES" \
#   --argjson images "$IMAGES" \
#   '{
#       namespaces: $namespaces,
#       images: $images
#   }')

# -----------------------------
# Cluster Inventory (Namespaces + Images)
# -----------------------------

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



# -----------------------------
# Merge All Info into JSON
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


echo "$FINAL_JSON" > full_inventory_{$SERVER_NAME}.json
echo "✅ Inventory saved to full_inventory_{$SERVER_NAME}.json"

# -----------------------------
# Save output into collector_output folder
# -----------------------------
OUTPUT_DIR="./collector_output"
mkdir -p "$OUTPUT_DIR"

OUTPUT_FILE="$OUTPUT_DIR/full_inventory_${SERVER_NAME}.json"
echo "$FINAL_JSON" > "$OUTPUT_FILE"

echo "✅ Inventory saved to $OUTPUT_FILE"