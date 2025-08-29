
🔹 1. Execution Environment

OS & Version:
Tested on Linux distributions (Ubuntu 20.04+).
Not supported on macOS or Windows (except via WSL/Linux VM).

Shell type:
Requires bash .

Dependencies:jq (bundled in bin/ with amd64 and arm64 versions).
crictl (bundled in bin/ with amd64 and arm64 versions).
Standard Linux tools: awk, sed, free, top, lscpu, lsblk, hostname, grep, base64, sha256sum, ip.
Permissions:
Requires root privileges. If not run as root, the script re-executes with sudo.


🔹 2. Inputs & Configuration

Parameters:
The script takes no required arguments. Example:
./collector_script.sh



Environment Variables:
None required. $PATH is automatically updated to include the bundled bin/ folder.

Configuration files:
If Kubernetes is present, it may read /etc/kubernetes/kubelet.conf.

Hardcoded values:Output directory: ./output (relative to script location).
Output filename: Result_<hostname>.json.

🔹 3. Output & Logging

What it prints:
[INFO], [WARN], and [ERROR] logs to both console and log file.
Human-readable progress messages.

Where logs are stored:
./output/output.log

Exit codes:0 = success
Non-zero = error (logged to output.log)
Main output:
JSON file saved at:
./output/Result_<hostname>.json



🔹 4. Safety & Impact

Read-only or modifying:
Purely read-only. Collects system and container metadata, does not modify system state.

Idempotency:
Safe to run multiple times. Each run overwrites the JSON in ./output/.

Rollback:
No changes are made; no rollback required.

Test mode:
No --dry-run option (script is always read-only).


🔹 5. Security

Credentials:
No credentials or secrets required.

Network calls:
None. Script only queries the local host.

File permissions:
Output directory ./output/ is created with default user permissions.
JSON files are not sensitive but can contain cluster metadata.


🔹 6. Usage Instructions

Make the script executable:
chmod +x collector_script.sh



Run the script:
./collector_script.sh


Check outputs:Logs: ./output/output.log
Results: ./output/Result_<hostname>.json

🔹 7. Support Boundaries

Scope:
Designed only for inventory collection on Linux hosts.

Supportability:
Maintained by the script provider. If it breaks due to missing tools (jq, crictl), ensure binaries exist in bin/.
