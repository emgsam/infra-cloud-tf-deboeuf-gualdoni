#!/usr/bin/env bash
# Las 12 pruebas de carga del trabajo final: réplicas 1, 3, 5 x usuarios 1, 2, 5, 10.
# Corre contra el cluster al que apunta kubectl (GKE o k3d), con el HPA apagado.
#
#   ./loadtest/ventas-matriz.sh                    # 60 s por prueba, unos 20 minutos en total
#   DURATION=30s REPLICAS="1 3" VUS="1 5" ./loadtest/ventas-matriz.sh
#
# Deja loadtest/resultados/<fecha>.csv con una fila por prueba (va a la tabla del informe).
set -euo pipefail

NS=${NS:-ventas}
DURATION=${DURATION:-60s}
REPLICAS=${REPLICAS:-"1 3 5"}
VUS=${VUS:-"1 2 5 10"}
DIR=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$DIR/resultados"
CSV="$DIR/resultados/$(date +%Y%m%d_%H%M).csv"

if kubectl -n "$NS" get hpa ventas-api >/dev/null 2>&1; then
  echo "El HPA ventas-api está prendido: apagalo (api.autoscaling.enabled=false) para fijar las réplicas." >&2
  exit 1
fi

kubectl -n "$NS" create configmap ventas-k6 --from-file="$DIR/ventas-k6.js" \
  --dry-run=client -o yaml | kubectl apply -f - >/dev/null

version=$(kubectl -n "$NS" exec deploy/ventas-api -- python -c \
  "import urllib.request,json;print(json.load(urllib.request.urlopen('http://localhost:8000/healthz'))['version'])")
echo "replicas,vus,duracion,version,pedidos,pedidos_por_segundo,p50_ms,p95_ms,p99_ms,errores_pct" > "$CSV"

for r in $REPLICAS; do
  kubectl -n "$NS" scale deploy/ventas-api --replicas="$r" >/dev/null
  kubectl -n "$NS" rollout status deploy/ventas-api --timeout=10m >/dev/null
  # Todas las réplicas con el modelo cargado antes de medir
  kubectl -n "$NS" wait pod -l app.kubernetes.io/name=ventas-api --for=condition=Ready --timeout=10m >/dev/null
  for v in $VUS; do
    echo "== réplicas $r, usuarios $v, $DURATION"
    kubectl -n "$NS" delete job ventas-k6 --ignore-not-found --wait >/dev/null
    sed -e "s/__VUS__/$v/" -e "s/__DURATION__/$DURATION/" "$DIR/ventas-k6-job.yaml" | kubectl apply -f - >/dev/null
    kubectl -n "$NS" wait job/ventas-k6 --for=condition=complete --timeout=15m >/dev/null \
      || kubectl -n "$NS" wait job/ventas-k6 --for=condition=failed --timeout=10s >/dev/null || true
    linea=$(kubectl -n "$NS" logs job/ventas-k6 | grep '^RESULTADO ' | tail -1 | cut -d' ' -f2-)
    [ -n "$linea" ] || { echo "k6 no devolvió resultado; logs:"; kubectl -n "$NS" logs job/ventas-k6 | tail -20; exit 1; }
    echo "   $linea"
    python3 - "$r" "$DURATION" "$version" "$linea" >> "$CSV" <<'PY'
import json, sys
r, dur, version, fila = sys.argv[1], sys.argv[2], sys.argv[3], json.loads(sys.argv[4])
print(",".join(str(x) for x in [r, fila["vus"], dur, version, fila["pedidos"], fila["pedidos_por_segundo"],
                                 fila["p50_ms"], fila["p95_ms"], fila["p99_ms"], fila["errores_pct"]]))
PY
  done
done

kubectl -n "$NS" delete job ventas-k6 --ignore-not-found >/dev/null
echo "Listo: $CSV"
column -s, -t < "$CSV"
