# README: Collector & Aggregator Packages

This guide explains how to copy, set up, and run the Collector and Aggregator packages on a Linux environment.

---

## 1. Copy the Package to the Linux Machine

Use `scp/rsync` or any suitable method to transfer the package to your desired node.

---

## 2. Extract the Package (if zipped)

Unzip the zipped file and extract the required package in your Home directory.

The packages should now be available in your home directory:

~/CollectorPackage
~/AggregatorPackage

---

## 3. Provide Write Permissions

Before modifying or deleting files, provide write permissions:

# Collector Package
chmod -R u+rwX ~/CollectorPackage

# Aggregator Package
chmod -R u+rwX ~/AggregatorPackage

---

## 4. Provide Executable Permissions

Make scripts and binaries executable:

# Collector Package
chmod u+x ~/CollectorPackage/collector_script.sh
chmod u+x ~/CollectorPackage/bin/*

# Aggregator Package
chmod u+x ~/AggregatorPackage/aggregator_script.sh
chmod u+x ~/AggregatorPackage/deps/bin/*

---

## 5. Fix CRLF Endings (if coming from Windows)

Convert line endings to Unix-style:

# Collector Package
sed -i 's/\r$//' ~/CollectorPackage/collector_script.sh

# Aggregator Package
sed -i 's/\r$//' ~/AggregatorPackage/aggregator_script.sh

---

## 6. Run the Scripts

After setting permissions, you can run the scripts as described below:

# Collector Package
~/CollectorPackage/collector_script.sh

# Aggregator Package
~/AggregatorPackage/aggregator_script.sh

---

## 7. Output

# Collector Package
- After running `collector_script.sh`, the output will be inside the `output` folder as `result_<hostname>.json`.
- **Note:** Copy all `result_<hostname>.json` files to the `collector_output` folder in the Aggregator package before running the aggregator script.

# Aggregator Package
1. Populate all the `result_<hostname>.json` files from the Collector package output into the `collector_output` folder inside the Aggregator package.
2. Run `aggregator_script.sh`.
3. After execution, the output log and CSV files will be available in the `output` folder of the Aggregator package.

---

"Refer to the internal README of each package for more details and usage instructions."
