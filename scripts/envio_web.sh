#!/usr/bin/env bash
# Envía a la web pública las medias de 10 minutos de las últimas 24 horas (sin gases).
#   sudo ./scripts/envio_web.sh --instalar   guarda la clave y programa el envío cada 30 minutos
#   sudo ./scripts/envio_web.sh              envía ahora
set -euo pipefail

CLAVE_FILE=/etc/sigma-web.curl   # fuera del repositorio, solo legible por root
CRON_FILE=/etc/cron.d/sigma-envio-web
URL="${SIGMA_WEB_URL:-https://frontend-2bnl7i.amplify.app/api/lecturas}"

if [[ $EUID -ne 0 ]]; then
  echo "[ERROR] Ejecútalo con sudo." >&2
  exit 1
fi

if [[ "${1:-}" == "--instalar" ]]; then
  if [[ ! -s "$CLAVE_FILE" ]]; then
    read -rsp "Clave SIGMA_TOKEN de la web: " TOKEN; echo
    [[ ${#TOKEN} -ge 32 ]] || { echo "[ERROR] La clave debe tener al menos 32 caracteres." >&2; exit 1; }
    install -m 600 /dev/null "$CLAVE_FILE"
    printf 'header = "Authorization: Bearer %s"\n' "$TOKEN" > "$CLAVE_FILE"
  fi
  RUTA="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/envio_web.sh"
  printf '1,31 * * * * root %s >> /var/log/sigma-web.log 2>&1\n' "$RUTA" > "$CRON_FILE"
  chmod 644 "$CRON_FILE"
  echo "Envío programado cada 30 minutos. Registro en /var/log/sigma-web.log"
  exit 0
fi

DATOS=$(docker exec -i sigma_timescaledb sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -tAq -v ON_ERROR_STOP=1' <<'SQL'
SELECT json_build_object('lecturas', json_agg(t ORDER BY t.ts)) FROM (
  SELECT node_id, time_bucket('10 minutes', ts) AS ts,
    round(avg(temperatura)::numeric,2) AS temperatura, round(avg(humedad)::numeric,2) AS humedad,
    round(avg(presion)::numeric,1) AS presion, round(avg(ruido_db)::numeric,1) AS ruido_db,
    round(avg(uv_index)::numeric,1) AS uv_index,
    round(avg(pm1_0) FILTER (WHERE sen65_status=0)::numeric,1) AS pm1_0,
    round(avg(pm2_5) FILTER (WHERE sen65_status=0)::numeric,1) AS pm2_5,
    round(avg(pm4_0) FILTER (WHERE sen65_status=0)::numeric,1) AS pm4_0,
    round(avg(pm10_0) FILTER (WHERE sen65_status=0)::numeric,1) AS pm10_0,
    round(avg(voc_index) FILTER (WHERE sen65_status=0)::numeric) AS voc_index,
    round(avg(nox_index) FILTER (WHERE sen65_status=0)::numeric) AS nox_index
  FROM telemetria
  WHERE node_id ~ '^SIGMA_NODE_(0[1-9]|10)$' AND ts >= now() - interval '24 hours'
  GROUP BY 1, 2
) t
HAVING count(*) > 0;
SQL
)

if [[ -z "$DATOS" ]]; then
  echo "$(date '+%F %T') sin lecturas que enviar"
  exit 0
fi

echo -n "$(date '+%F %T') "
printf '%s' "$DATOS" | curl -sS --fail-with-body --max-time 60 -K "$CLAVE_FILE" \
  -H "Content-Type: application/json" --data-binary @- "$URL"
echo
