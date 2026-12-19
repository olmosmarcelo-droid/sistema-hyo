#!/usr/bin/env bash
# Sistema H&O - crea el servidor gratuito del robot en Oracle Cloud (Always Free).
# Se ejecuta en la Cloud Shell de Oracle (ya autenticada). No usa ni pide claves de clientes.
# Crea, si no existen: red "red-robot" con salida a internet, y la instancia "robot-hyo"
# (Ampere A1.Flex, 2 OCPU, 12 GB, Ubuntu 24.04). La llave SSH queda solo en esta Cloud Shell.
set -uo pipefail
R="${OCI_REGION:-sa-saopaulo-1}"
ok() { echo "  ✔ $*"; }
paso() { echo; echo "▶ $*"; }
falla() { echo; echo "✖ $*"; exit 1; }

paso "Cuenta"
T="${OCI_TENANCY:-}"
[ -z "$T" ] && T=$(oci os ns get-metadata --query 'data."default-s3-compartment-id"' --raw-output 2>/dev/null)
[ -z "$T" ] && falla "No se pudo leer la cuenta (tenancy)."
ok "cuenta lista"

paso "Llave SSH (queda solo en esta Cloud Shell)"
mkdir -p ~/.ssh
[ -f ~/.ssh/robot_hyo.pub ] || ssh-keygen -t rsa -b 4096 -N '' -C robot-hyo -q -f ~/.ssh/robot_hyo
[ -f ~/.ssh/robot_hyo.pub ] || falla "No se pudo crear la llave SSH."
ok "llave ~/.ssh/robot_hyo"

paso "Red"
VCN=$(oci network vcn list -c "$T" --display-name red-robot --query 'data[0].id' --raw-output 2>/dev/null)
if [ -z "$VCN" ] || [ "$VCN" = "None" ]; then
  VCN=$(oci network vcn create -c "$T" --display-name red-robot --cidr-blocks '["10.0.0.0/16"]' --dns-label redrobot \
        --wait-for-state AVAILABLE --query 'data.id' --raw-output) || falla "No se pudo crear la red."
fi
ok "red-robot"
IGW=$(oci network internet-gateway list -c "$T" --vcn-id "$VCN" --query 'data[0].id' --raw-output 2>/dev/null)
if [ -z "$IGW" ] || [ "$IGW" = "None" ]; then
  IGW=$(oci network internet-gateway create -c "$T" --vcn-id "$VCN" --is-enabled true --display-name salida-internet \
        --wait-for-state AVAILABLE --query 'data.id' --raw-output) || falla "No se pudo crear la salida a internet."
fi
RT=$(oci network vcn get --vcn-id "$VCN" --query 'data."default-route-table-id"' --raw-output)
oci network route-table update --rt-id "$RT" --force \
  --route-rules "[{\"destination\":\"0.0.0.0/0\",\"destinationType\":\"CIDR_BLOCK\",\"networkEntityId\":\"$IGW\"}]" >/dev/null \
  || falla "No se pudo configurar la ruta a internet."
ok "salida a internet"
SUB=$(oci network subnet list -c "$T" --vcn-id "$VCN" --query 'data[0].id' --raw-output 2>/dev/null)
if [ -z "$SUB" ] || [ "$SUB" = "None" ]; then
  SUB=$(oci network subnet create -c "$T" --vcn-id "$VCN" --cidr-block 10.0.0.0/24 --display-name subred-publica --dns-label publica \
        --wait-for-state AVAILABLE --query 'data.id' --raw-output) || falla "No se pudo crear la subred."
fi
ok "subred pública"

paso "Servidor robot-hyo"
INST=$(oci compute instance list -c "$T" --display-name robot-hyo --query 'data[?"lifecycle-state"!=`TERMINATED` && "lifecycle-state"!=`TERMINATING`] | [0].id' --raw-output 2>/dev/null)
if [ -n "$INST" ] && [ "$INST" != "None" ]; then
  echo "  … ya existe; esperando que esté funcionando"
  for i in $(seq 1 40); do E=$(oci compute instance get --instance-id "$INST" --query 'data."lifecycle-state"' --raw-output 2>/dev/null); [ "$E" = "RUNNING" ] && break; sleep 15; done
fi
if [ -z "$INST" ] || [ "$INST" = "None" ]; then
  IMG=$(oci compute image list -c "$T" --operating-system "Canonical Ubuntu" --operating-system-version "24.04" \
        --shape VM.Standard.A1.Flex --sort-by TIMECREATED --sort-order DESC \
        --query 'data[?!contains("display-name", `Minimal`)] | [0].id' --raw-output 2>/dev/null)
  [ -z "$IMG" ] || [ "$IMG" = "None" ] && falla "No se encontró la imagen Ubuntu 24.04 para Ampere."
  LANZADO=""
  ADS=$(oci iam availability-domain list -c "$T" --query 'data[].name' --raw-output | tr -d '[]",')
  echo "  Oracle a veces no tiene lugar para la máquina gratis: se prueba cada 1 minuto, hasta 30 veces."
  echo "  Dejá la pantalla prendida. Si se corta, volvé a pegar la misma línea."
  for N in $(seq 1 30); do
    YA=$(oci compute instance list -c "$T" --display-name robot-hyo --query 'data[?"lifecycle-state"!=`TERMINATED` && "lifecycle-state"!=`TERMINATING`] | [0].id' --raw-output 2>/dev/null)
    if [[ "$YA" == ocid1.instance* ]]; then INST="$YA"; LANZADO=1; break; fi
    for AD in $ADS; do
      SAL=$(timeout 120 oci compute instance launch -c "$T" --availability-domain "$AD" --display-name robot-hyo \
            --shape VM.Standard.A1.Flex --shape-config '{"ocpus":2,"memoryInGBs":12}' \
            --image-id "$IMG" --subnet-id "$SUB" --assign-public-ip true \
            --ssh-authorized-keys-file ~/.ssh/robot_hyo.pub --no-retry \
            --query 'data.id' --raw-output 2>/tmp/robot_err.txt | grep -o 'ocid1.instance[^"]*' | head -1)
      if [[ "$SAL" == ocid1.instance* ]]; then INST="$SAL"; LANZADO=1; break 2; fi
    done
    if grep -qi "capacity" /tmp/robot_err.txt; then M="sin lugar libre"
    elif grep -qi "TooManyRequests" /tmp/robot_err.txt; then M="Oracle pide esperar"
    elif [ ! -s /tmp/robot_err.txt ]; then M="no respondió a tiempo"
    else M="error: $(grep -i '"message"' /tmp/robot_err.txt | head -1 | cut -c1-120)"; fi
    echo "  intento $N de 30: $M — $(date +%H:%M) — reintento en 1 minuto"
    sleep 60
  done
  if [ -n "$LANZADO" ]; then
    echo "  ✔ Oracle aceptó: encendiendo el servidor…"
    for i in $(seq 1 40); do E=$(oci compute instance get --instance-id "$INST" --query 'data."lifecycle-state"' --raw-output 2>/dev/null); [ "$E" = "RUNNING" ] && break; sleep 15; done
  fi
  [ -z "$LANZADO" ] && falla "No se pudo crear todavía (sin lugar en Oracle o pidió esperar). Hay que reintentar en unos minutos con el mismo comando."
fi
ok "robot-hyo funcionando"
IP=$(oci compute instance list-vnics --instance-id "$INST" --query 'data[0]."public-ip"' --raw-output)
echo "$IP" > ~/.robot_hyo_ip
echo
echo "════════════════════════════════════════"
echo "  LISTO. Servidor robot-hyo creado."
echo "  IP pública: $IP"
echo "════════════════════════════════════════"
