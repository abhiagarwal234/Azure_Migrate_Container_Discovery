# 📘 Aggregator Script – README  

---

## 🔹 1. Execution Environment  

- **OS & Version**  
  - Tested on **Linux (Ubuntu 20.04+)**  
  - Should also work on **RHEL/CentOS** with `bash` installed  
  - Not tested on macOS or Windows  

- **Shell type**  
  - `bash` (script uses bash-specific features like `[[ ]]`, `trap`, and arrays)  

- **Dependencies**  
  - `jq` → bundled inside `deps/bin/jq` (no system-wide install required)  

- **Permissions**  
  - Runs under a **normal Linux user** (no `sudo` required)  
  - Needs **read/write permissions** on the working directory  

---

## 🔹 2. Inputs & Configuration  

- **Parameters**  
  - No command-line arguments required  
  - Script auto-discovers JSON files under `./inventory/`  

- **Environment Variables**  
  - None required  

- **Configuration files**  
  - `./inventory/*.json` → Per-server inventory JSON files (collected earlier by the Collector script)  

- **Hardcoded values**  
  - Paths like `./inventory`, `./deps/bin/jq`, and `./aggregator_output` are defined at the top of the script  
  - These can be customized if needed  

---

## 🔹 3. Output & Logging  

- **What it prints**  
  - Informational `[INFO]` and error `[ERROR]` logs on console  

- **Logs**  
  - A persistent log file is created:  
    ```
    ./aggregator_output/aggregator_errors.log
    ```  
  - Errors and execution details are appended here  

- **Output files** (all generated inside `./aggregator_output/`):  
  - `clusters_aggregated.json` → Aggregated per-cluster data  
  - `clusters_aggregated.csv` → CSV export of above  
  - `clusters_summary.json` → Summary counts (servers, containers, clusters, images)  
  - `clusters_summary.csv` → CSV export of summary  
  - `servers_inventory.csv` → Flattened server-level details  
  - `containers_inventory.csv` → Flattened container-level details  

- **Exit codes**  
  - `0` → Success  
  - `1` → Dependency missing or unexpected script failure  

---

## 🔹 4. Safety & Impact  

- **Read-only or modifying?** → Read-only. Consumes JSON inventory files and writes aggregated reports. No changes to systems.  
- **Idempotency** → Safe to run multiple times. Output files will be overwritten.  
- **Rollback** → Just delete the generated `aggregator_output/` directory.  
- **Test mode** → No explicit `--dry-run`, but script is safe by design.  

---

## 🔹 5. Security  

- **Credentials** → No passwords or API keys required  
- **Network calls** → None (all processing is local)  
- **File permissions** → Output directory/files are created with user-level permissions  
- Logs may contain inventory details, but no secrets  

---

## 🔹 6. Usage Instructions  

### **Pre-steps – Aggregator Package Setup**  

1. **Fix directory write permissions** (so you can manage files without sudo):  
   ```bash
   chmod -R u+rwX ~/AggregatorPackage
   ```
   *(Run in normal mode — no sudo required)*  

   ---
   **NOTE**: If you want to **DELETE** a file/dir, you must have write permission on it.  
   After providing write permissions to the directory, you can safely delete files without needing `sudo`.  
   ---

2. **Provide executable permissions to scripts and binaries**:  
   ```bash
   chmod u+x ~/AggregatorPackage/aggregator_script.sh
   chmod u+x ~/AggregatorPackage/deps/bin/*
   ```
   *(Run in normal mode — no sudo required)*  

3. **Fix CRLF endings** (if file was transferred from Windows):  
   ```bash
   sed -i 's/\r$//' ~/AggregatorPackage/aggregator_script.sh
   ```
   *(Run in normal mode — no sudo required)*  

4. **Ensure inventory folder & jq binary exist**:  
   - `~/AggregatorPackage/inventory/` → Must contain JSON files from the **Collector script**  
   - `~/AggregatorPackage/deps/bin/jq` → Must be present and executable  

---

### **Run the script**  

```bash
cd ~/AggregatorPackage
./aggregator_script.sh
```  

---

### **Post-steps**  

- **Check output directory**:  
  ```bash
  ./aggregator_output/
  ```  

- **Review error log for warnings or failures**:  
  ```bash
  ./aggregator_output/aggregator_errors.log
  ```  

---

## 🔹 7. Support Boundaries  

- **Scope** → Purpose is to aggregate collector outputs into a single view of clusters, servers, containers  
- **Customization** →  
  - You can adjust folder paths (`INVENTORY_DIR`, `OUTPUT_DIR`, `JQ_BIN`) at the top of the script  
  - Do not modify core jq expressions unless you know the JSON schema well  
- **Supportability** → Intended for internal use by your automation/infra team.  
  - If script breaks due to schema changes, adjustments will need to be made by maintainers  
