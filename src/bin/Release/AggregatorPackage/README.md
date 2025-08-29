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
  - `jq` → bundled inside `/bin/jq` (no system-wide install required)

- **Permissions**
  - Runs under a **normal Linux user** (no `sudo` required)
  - Needs **read/write permissions** on the working directory

---

## 🔹 2. Inputs & Configuration

- **Parameters**
  - No command-line arguments required
  - Script auto-discovers JSON files under `./collector_output/`

- **Environment Variables**
  - None required

- **Configuration files**
  - `./collector_output/*.json` → Per-server inventory JSON files (collected earlier by the Collector script)

- **Hardcoded values**
  - Paths like `./collector_output`, `./bin/jq`, and `./output` are defined at the top of the script
  - These can be customized if needed

---

## 🔹 3. Output & Logging

- **What it prints**
  - Informational `[INFO]` and error `[ERROR]` logs on console

- **Logs**
  - A persistent log file is created:
    ```
    ./output/aggregator_errors.log
    ```
  - Errors and execution details are appended here

- **Output files** (all generated inside `./output/`):
  - `cluster_inventory.csv` → CSV export of above
  - `summary.csv` → CSV export of summary
  - `servers_inventory.csv` → Flattened server-level details
  - `containers_inventory.csv` → Flattened container-level details

- **Exit codes**
  - `0` → Success
  - `1` → Dependency missing or unexpected script failure

---

## 🔹 4. Safety & Impact

- **Read-only or modifying?** → Read-only. Consumes JSON inventory files and writes aggregated reports. No changes to systems.
- **Idempotency** → Safe to run multiple times. Output files will be overwritten.
- **Rollback** → Just delete the generated `output/` directory.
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
   chmod -R u+rwX ./AggregatorPackage
   ```
   *(Run in normal mode — no sudo required)*

2. **Provide executable permissions to scripts and binaries**:
   ```bash
   cd AggregatorPackage
   chmod u+x ./aggregator_script.sh
   chmod u+x ./bin/*
   ```
   *(Run in normal mode — no sudo required)*

3. **Fix CRLF endings** (if file was transferred from Windows):
   ```bash
   cd AggregatorPackage
   sed -i 's/\r$//' ./aggregator_script.sh
   ```
   *(Run in normal mode — no sudo required)*

4. **Ensure collector_output folder & jq binary exist**:
   - `~/AggregatorPackage/collector_output/` → Must contain JSON files from the **Collector script**
   - `~/AggregatorPackage/bin/jq` → Must be present and executable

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
  ./output/
  ```

- **Review error log for warnings or failures**:
  ```bash
  ./output/output.log
  ```

---

## 🔹 7. Support Boundaries

- **Scope** → Purpose is to aggregate collector outputs into a single view of clusters, servers, containers
- **Supportability** → Intended for internal use by your automation/infra team.
  - If script breaks due to schema changes, adjustments will need to be made by maintainers
