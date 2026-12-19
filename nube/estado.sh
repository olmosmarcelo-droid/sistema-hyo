#!/usr/bin/env bash
# Sistema H&O - muestra el estado del servidor robot-hyo (solo lectura).
T="${OCI_TENANCY:-}"; [ -z "$T" ] && T=$(oci os ns get-metadata --query 'data."default-s3-compartment-id"' --raw-output 2>/dev/null)
oci compute instance list -c "$T" --query 'data[].{nombre:"display-name",estado:"lifecycle-state",forma:shape}' --output table 2>&1 | tail -20
for I in $(oci compute instance list -c "$T" --display-name robot-hyo --lifecycle-state RUNNING --query 'data[].id' --raw-output 2>/dev/null | tr -d '[]",'); do
  echo "IP pública: $(oci compute instance list-vnics --instance-id "$I" --query 'data[0]."public-ip"' --raw-output)"
done
