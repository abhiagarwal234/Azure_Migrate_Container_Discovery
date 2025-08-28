#!/bin/bash

#############################################
# Aggregator Script with Error Handling & Logging
#############################################

# ==============================
# Setup Directories
# ==============================
JQ_BIN="/bin/jq"

INVENTORY_DIR="./collector_output"   # renamed input folder
OUTPUT_DIR="./output"                # renamed output folder
mkdir -p "$OUTPUT_DIR"

# ==============================
# Setup Error Logging
# ==============================
LOG_FILE="$OUTPUT_DIR/aggregator_errors.log"
: > "$LOG_FILE"   # clear log file

log_info()  { echo "[INFO]  $*" | tee -a "$LOG_FILE"; }
log_error() { echo "[ERROR] $*" | tee -a "$LOG_FILE" >&2; }

trap 'log_error "Script failed unexpectedly at line $LINENO. See $LOG_FILE for details."; exit 1' ERR
set -o errtrace

log_info "Starting Aggregator Script..."

# ==============================
# Check Dependencies
# ==============================
if [[ ! -x "$JQ_BIN" ]]; then
    log_error "jq binary not found at $JQ_BIN"
    exit 1
fi
log_info "jq available at $JQ_BIN"

# ==============================
# Define Output Files
# ==============================
OUTPUT_CSV="$OUTPUT_DIR/cluster_inventory.csv"   # renamed
SUMMARY_CSV="$OUTPUT_DIR/summary.csv"            # renamed

SERVER_CSV="$OUTPUT_DIR/servers_inventory.csv"
CONTAINER_CSV="$OUTPUT_DIR/containers_inventory.csv"

# ==============================
# Aggregated Data Variables
# ==============================
TOTAL_SERVERS=0
SERVERS_WITH_CONTAINERS=0
TOTAL_CONTAINERS=0
IMAGES_TMP=$(mktemp)
> "$IMAGES_TMP"   # empty tmp file for images

# ==============================
# Prepare CSV Headers
# ==============================
echo "Host Server,FQDN,IP Address,OS Type,OS Version,Kernel Version,Memory,CPU Cores,CPU Metadata,CPU Usage Percent,Memory Usage Percent,Disk Count,Disk Names,Is Container Host,Container Runtime1,Container Runtime1 Version,Container Runtime2,Container Runtime2 Version,Container Runtime3,Container Runtime3 Version,Containers Count,Pods Count,Is K8s Node,Node Type,Kubernetes Version,Cluster Hash" > "$SERVER_CSV"

echo "Container ID,Container Name,Image ID,Image Name,Image Tag,Host Server,Runtime,CPU Limit,Memory Limit MB,Running As Root,Entrypoint,Command,Namespace,Is Stateful,Exposed Ports,Host Port Mapping,Restart Policy,Network Mode,Labels,Env Vars" > "$CONTAINER_CSV"

echo "Cluster CA,User Nodes,System Nodes,Pods Count,Namespaces,Namespace Count,Cluster Versions" > "$OUTPUT_CSV"

# ==============================
# Process Inventory Files
# ==============================
for file in "$INVENTORY_DIR"/*.json; do
    [[ -f "$file" ]] || { log_info "No inventory JSON files found."; break; }

    TOTAL_SERVERS=$((TOTAL_SERVERS+1))

    CA_CRT=$("$JQ_BIN" -r '.server_inventory.k8s_cluster."ca.crt"' "$file")
    SERVER_NAME=$("$JQ_BIN" -r '.server_inventory.server_name' "$file")
    CPU_USAGE_PERCENT=$("$JQ_BIN" -r '.server_inventory.cpu_usage_percent // 0' "$file")
    MEMORY_USAGE_PERCENT=$("$JQ_BIN" -r '.server_inventory.memory_usage_percent // 0' "$file")
    NODE_TYPE=$("$JQ_BIN" -r '.server_inventory.node_type' "$file")
    POD_COUNT=$("$JQ_BIN" -r '.server_inventory.pods_count // 0' "$file")
    K8S_VERSION=$("$JQ_BIN" -r '.server_inventory.kubernetes_version // "unknown"' "$file")
    NS_JSON=$("$JQ_BIN" -r '.cluster_inventory.namespaces // []' "$file")
    IS_CONTAINER=$("$JQ_BIN" -r '.server_inventory.is_container_host // false' "$file")

    [[ "$IS_CONTAINER" == "true" ]] && SERVERS_WITH_CONTAINERS=$((SERVERS_WITH_CONTAINERS+1))

    CONTAINERS=$("$JQ_BIN" -r '.server_inventory.containers_count // 0' "$file")
    TOTAL_CONTAINERS=$((TOTAL_CONTAINERS+CONTAINERS))

    "$JQ_BIN" -r '.cluster_inventory.images[]? // empty' "$file" >> "$IMAGES_TMP"

    # ---- Server CSV Row ----
    "$JQ_BIN" -r '
    [
        .server_inventory.server_name,
        .server_inventory.fqdn,
        .server_inventory.ip_address,
        .server_inventory.os_type,
        .server_inventory.os_version,
        .server_inventory.kernel_version,
        .server_inventory.memory,
        .server_inventory.cpu_cores,
        .server_inventory.cpu_metadata,
        .server_inventory.cpu_usage_percent,
        .server_inventory.memory_usage_percent,
        .server_inventory.disk_count,
        .server_inventory.disk_names,
        .server_inventory.is_container_host,
        .server_inventory.container_runtime1,
        .server_inventory.container_runtime1_version,
        .server_inventory.container_runtime2,
        .server_inventory.container_runtime2_version,
        .server_inventory.container_runtime3,
        .server_inventory.container_runtime3_version,
        .server_inventory.containers_count,
        .server_inventory.pods_count,
        .server_inventory.is_k8s_node,
        .server_inventory.node_type,
        .server_inventory.kubernetes_version,
        .server_inventory.k8s_cluster["ca.crt"]
    ] | @csv
    ' "$file" >> "$SERVER_CSV" || log_error "Failed processing server data from $file"

    # ---- Container CSV Rows ----
    "$JQ_BIN" -r '
    .container_inventory | to_entries[]? |
    [
        .key,
        .value.container_name,
        .value.image_id,
        .value.image_name,
        .value.image_tag,
        .value.host_server,
        .value.runtime,
        .value.cpu_limit,
        .value.memory_limit_mb,
        .value.running_as_root,
        .value.entrypoint,
        .value.command,
        .value.namespace,
        .value.is_stateful,
        (.value.exposed_ports | tojson),
        (.value.host_port_mapping | tojson),
        .value.restart_policy,
        .value.network_mode,
        (.value.labels | tojson),
        (.value.env_vars | tostring)
    ] | @csv
    ' "$file" >> "$CONTAINER_CSV" || log_error "Failed processing container data from $file"

    # ---- Aggregated Cluster CSV Row ----
    if [[ -n "$CA_CRT" && "$CA_CRT" != "null" && -n "$SERVER_NAME" && "$SERVER_NAME" != "null" ]]; then
        if [[ "$NODE_TYPE" == "user" ]]; then
            IS_USER=1; IS_SYSTEM=0
        else
            IS_USER=0; IS_SYSTEM=1
        fi

        echo "\"$CA_CRT\",\"$IS_USER\",\"$IS_SYSTEM\",\"$POD_COUNT\",\"$(echo "$NS_JSON" | "$JQ_BIN" -r '.[]' | paste -sd';' -)\",\"$(echo "$NS_JSON" | "$JQ_BIN" length)\",\"$K8S_VERSION\"" >> "$OUTPUT_CSV"
    fi
done

# ==============================
# Summary File Generation
# ==============================
TOTAL_IMAGES=$(sort -u "$IMAGES_TMP" | wc -l)
TOTAL_CLUSTERS=$(($(wc -l < "$OUTPUT_CSV") - 1)) # minus header

echo "Servers Scanned,Servers With Containers,Total Containers,Total Unique Images,Total K8s Clusters" > "$SUMMARY_CSV"
echo "$TOTAL_SERVERS,$SERVERS_WITH_CONTAINERS,$TOTAL_CONTAINERS,$TOTAL_IMAGES,$TOTAL_CLUSTERS" >> "$SUMMARY_CSV"

#############################################
# Final Output
#############################################
log_info "✅ Aggregation complete. Results saved to $OUTPUT_DIR:"
for f in "$OUTPUT_CSV" "$SUMMARY_CSV" "$SERVER_CSV" "$CONTAINER_CSV"; do
    [[ -f "$f" ]] && log_info " - $f"
done
log_info "Errors (if any) logged to: $LOG_FILE"
