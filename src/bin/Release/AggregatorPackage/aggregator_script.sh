#!/bin/bash

DEPS_DIR="./deps"
JQ_BIN="$DEPS_DIR/bin/jq"

INVENTORY_DIR="./inventory"  # folder with JSON files
OUTPUT_DIR="./aggregator_output"

# Ensure jq is available
if [[ ! -x "$JQ_BIN" ]]; then
    echo "jq not found in $JQ_BIN"
    exit 1
fi

# Create output directory
mkdir -p "$OUTPUT_DIR"

# Define output files inside the output directory
OUTPUT_JSON="$OUTPUT_DIR/clusters_aggregated.json"
OUTPUT_CSV="$OUTPUT_DIR/clusters_aggregated.csv"

SUMMARY_JSON="$OUTPUT_DIR/clusters_summary.json"
SUMMARY_CSV="$OUTPUT_DIR/clusters_summary.csv"

SERVER_CSV="$OUTPUT_DIR/servers_inventory.csv"
CONTAINER_CSV="$OUTPUT_DIR/containers_inventory.csv"

# Start fresh JSON files
"$JQ_BIN" -n '{}' > "$OUTPUT_JSON"
"$JQ_BIN" -n '{}' > "$SUMMARY_JSON"

# -------------------------------
# Aggregated data
# -------------------------------
TOTAL_SERVERS=0
SERVERS_WITH_CONTAINERS=0
TOTAL_CONTAINERS=0
IMAGES_TMP=$(mktemp)
> "$IMAGES_TMP"   # empty tmp file for images

# Prepare server and container CSVs
echo "Server_Name,FQDN,Hostname,IP_Address,OS_Type,OS_Name,OS_Version,Kernel_Version,Memory,CPU_Cores,CPU_Metadata,CPU_Usage_Percent,Memory_Usage_Percent,Disk_Count,Disk_Names,Is_Container_Host,Container_Runtime1,Container_Runtime1_Version,Container_Runtime2,Container_Runtime2_Version,Container_Runtime3,Container_Runtime3_Version,Containers_Count,Pods_Count,Is_K8s_Node,Node_Type,Kubernetes_Version,Cluster_Hash" > "$SERVER_CSV"

echo "Container_ID,Container_Name,Image_ID,Image_Name,Image_Tag,Host_Server,Runtime,CPU_Limit,Memory_Limit_MB,Running_As_Root,Entrypoint,Command,Namespace,Is_Stateful,Exposed_Ports,Host_Port_Mapping,Restart_Policy,Network_Mode,Labels,Env_Vars" > "$CONTAINER_CSV"

for file in "$INVENTORY_DIR"/*.json; do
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
    if [[ "$IS_CONTAINER" == "true" ]]; then
        SERVERS_WITH_CONTAINERS=$((SERVERS_WITH_CONTAINERS+1))
    fi
    CONTAINERS=$("$JQ_BIN" -r '.server_inventory.containers_count // 0' "$file")
    TOTAL_CONTAINERS=$((TOTAL_CONTAINERS+CONTAINERS))

    "$JQ_BIN" -r '.cluster_inventory.images[]? // empty' "$file" >> "$IMAGES_TMP"

    # -------- Server CSV Row --------
    "$JQ_BIN" -r '
    [
        .server_inventory.server_name,
        .server_inventory.fqdn,
        .server_inventory.hostname_uname,
        .server_inventory.ip_address,
        .server_inventory.os_type,
        .server_inventory.os_name,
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
    ' "$file" >> "$SERVER_CSV"

    # -------- Container CSV Rows --------
    "$JQ_BIN" -r '
    .container_inventory | to_entries[] |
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
    ' "$file" >> "$CONTAINER_CSV"

    # -------- Aggregated Cluster JSON --------
    if [[ -z "$CA_CRT" || "$CA_CRT" == "null" || -z "$SERVER_NAME" || "$SERVER_NAME" == "null" ]]; then
        continue
    fi

    if [[ "$NODE_TYPE" == "user" ]]; then
        IS_USER=1
        IS_SYSTEM=0
    else
        IS_USER=0
        IS_SYSTEM=1
    fi

    TMP_JSON=$(mktemp)
    "$JQ_BIN" --arg ca "$CA_CRT" \
       --arg srv "$SERVER_NAME" \
       --arg ver "$K8S_VERSION" \
       --argjson add_user $IS_USER \
       --argjson add_system $IS_SYSTEM \
       --argjson add_pods $POD_COUNT \
       --argjson ns "$NS_JSON" '
        .[$ca] |= (
            . // {
                servers: [],
                user_nodes: 0,
                system_nodes: 0,
                pods_count: 0,
                namespaces: [],
                namespace_count: 0,
                kubernetes_versions: []
            }
            | .servers |= ((. // []) + [$srv] | unique)
            | .user_nodes += $add_user
            | .system_nodes += $add_system
            | .pods_count += $add_pods
            | .namespaces |= ((. // []) + $ns | unique)
            | .namespace_count = (.namespaces | length)
            | .kubernetes_versions |= ((. // []) + [$ver] | unique)
        )
    ' "$OUTPUT_JSON" > "$TMP_JSON" && mv "$TMP_JSON" "$OUTPUT_JSON"
done

# -------------------------------
# Summary file generation
# -------------------------------
TOTAL_IMAGES=$(sort -u "$IMAGES_TMP" | wc -l)
TOTAL_CLUSTERS=$("$JQ_BIN" 'keys | length' "$OUTPUT_JSON")

"$JQ_BIN" -n \
    --argjson servers $TOTAL_SERVERS \
    --argjson servers_with_containers $SERVERS_WITH_CONTAINERS \
    --argjson containers $TOTAL_CONTAINERS \
    --argjson images $TOTAL_IMAGES \
    --argjson clusters $TOTAL_CLUSTERS \
    '{
        total_servers_scanned: $servers,
        servers_with_containers: $servers_with_containers,
        total_containers: $containers,
        total_unique_images: $images,
        total_k8s_clusters: $clusters
    }' > "$SUMMARY_JSON"

# -------------------------------
# Convert JSON → CSV
# -------------------------------

# Aggregated CSV
echo "Cluster_CA,User_Nodes,System_Nodes,Pods_Count,Namespaces,Namespace_Count,Cluster_Versions" > "$OUTPUT_CSV"
"$JQ_BIN" -r '
to_entries[] |
[
    .key,
    .value.user_nodes,
    .value.system_nodes,
    .value.pods_count,
    (.value.namespaces | join(";")),
    .value.namespace_count,
    (.value.kubernetes_versions | join(";"))
] | @csv
' "$OUTPUT_JSON" >> "$OUTPUT_CSV"

# Summary CSV
echo "Total_Servers_Scanned,Servers_With_Containers,Total_Containers,Total_Unique_Images,Total_K8s_Clusters" > "$SUMMARY_CSV"
"$JQ_BIN" -r '
[
    .total_servers_scanned,
    .servers_with_containers,
    .total_containers,
    .total_unique_images,
    .total_k8s_clusters
] | @csv
' "$SUMMARY_JSON" >> "$SUMMARY_CSV"

echo "✅ Generated files in $OUTPUT_DIR:"
echo " - $OUTPUT_JSON"
echo " - $OUTPUT_CSV"
echo " - $SUMMARY_JSON"
echo " - $SUMMARY_CSV"
echo " - $SERVER_CSV"
echo " - $CONTAINER_CSV"
