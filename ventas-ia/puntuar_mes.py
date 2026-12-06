"""Corrida de cierre de mes: puntúa todas las compras cliente-mes de un mes llamando a la API.

Es la carga real del servicio: unas 600 compras por mes, enviadas en paralelo a /predict
(Kubernetes la reparte entre las réplicas y el HPA la usa para escalar). Corre como Job,
con la misma imagen que el trainer, porque necesita leer las facturas.

Cada compra se manda como la mandaría el ERP: los códigos de artículo con su cantidad.
Al final imprime un resumen (latencias, errores y cuántas posibles ventas perdidas hubo).

Ejemplos:
  python puntuar_mes.py --datos ../datos --api http://localhost:8000 --mes 2026-09
  MES=auto API_URL=http://ventas-api:8000 python puntuar_mes.py     # el último mes con datos
"""

from __future__ import annotations

import argparse
import json
import os
import statistics
import sys
import time
import urllib.error
import urllib.request
from collections import Counter
from concurrent.futures import ThreadPoolExecutor

import pandas as pd

from ventas.datos import FAMILIA_SECO, cargar_lineas


def _args(argv=None) -> argparse.Namespace:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--datos", default=os.environ.get("DATA_URI", "../datos"))
    p.add_argument("--api", default=os.environ.get("API_URL", "http://localhost:8000"))
    p.add_argument("--mes", default=os.environ.get("MES", "auto"), help="AAAA-MM o auto (el último mes con datos)")
    p.add_argument("--paralelo", type=int, default=int(os.environ.get("PARALELO", "8")),
                   help="pedidos simultáneos a la API (default 8)")
    p.add_argument("--repeticiones", type=int, default=int(os.environ.get("REPETICIONES", "1")),
                   help="cuántas veces se manda el mes completo (para estirar la prueba del HPA)")
    return p.parse_args(argv)


def armar_pedidos(lineas: pd.DataFrame, mes: str) -> tuple[str, list[dict]]:
    """Un pedido por cliente con todo lo que compró en el mes (familia seco)."""
    seco = lineas[lineas["familia"] == FAMILIA_SECO].copy()
    seco["mes"] = pd.to_datetime(seco["fecha"]).dt.to_period("M").astype(str)
    if mes == "auto":
        mes = seco["mes"].max()
    del_mes = seco[seco["mes"] == mes]
    if del_mes.empty:
        raise ValueError(f"no hay compras en {mes}")
    pedidos = []
    for cliente, grupo in del_mes.groupby("cliente_id"):
        articulos = grupo.groupby("articulo_codigo")["cantidad"].sum()
        pedidos.append({
            "cliente": int(cliente), "mes": mes,
            "articulos": [{"codigo": str(c), "cantidad": float(q)} for c, q in articulos.items()],
        })
    return mes, pedidos


def _enviar(api: str, pedido: dict) -> tuple[int, float, list]:
    cuerpo = json.dumps(pedido).encode()
    req = urllib.request.Request(f"{api}/predict", data=cuerpo, headers={"content-type": "application/json"})
    inicio = time.perf_counter()
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            datos = json.loads(r.read())
            return r.status, time.perf_counter() - inicio, datos.get("sugerencias", [])
    except urllib.error.HTTPError as e:
        return e.code, time.perf_counter() - inicio, []
    except OSError:
        return 0, time.perf_counter() - inicio, []


def puntuar(api: str, pedidos: list[dict], paralelo: int) -> dict:
    inicio = time.perf_counter()
    with ThreadPoolExecutor(max_workers=paralelo) as ex:
        resultados = list(ex.map(lambda p: _enviar(api, p), pedidos))
    total = time.perf_counter() - inicio
    latencias = sorted(r[1] * 1000 for r in resultados)
    ok = [r for r in resultados if r[0] == 200]
    por_accesorio = Counter(s["accesorio"] for r in ok for s in r[2])
    prioridades = Counter(s["prioridad"] for r in ok for s in r[2])
    return {
        "pedidos": len(pedidos),
        "ok": len(ok),
        "errores": len(pedidos) - len(ok),
        "segundos": round(total, 1),
        "pedidos_por_segundo": round(len(pedidos) / total, 1) if total else None,
        "latencia_p50_ms": round(statistics.median(latencias), 1),
        "latencia_p95_ms": round(latencias[int(0.95 * (len(latencias) - 1))], 1),
        "sugerencias": sum(por_accesorio.values()),
        "clientes_con_sugerencias": sum(1 for r in ok if r[2]),
        "por_prioridad": dict(prioridades),
        "top_accesorios": dict(por_accesorio.most_common(5)),
    }


def main(argv=None) -> dict:
    a = _args(argv)
    lineas, _ = cargar_lineas(a.datos)
    mes, pedidos = armar_pedidos(lineas, a.mes)
    print(f"== puntuando {len(pedidos)} compras de {mes} contra {a.api} "
          f"({a.paralelo} en paralelo, {a.repeticiones} vuelta(s))", flush=True)
    resumen = {}
    for vuelta in range(1, a.repeticiones + 1):
        resumen = {"mes": mes, "vuelta": vuelta, **puntuar(a.api, pedidos, a.paralelo)}
        print(json.dumps(resumen, ensure_ascii=False), flush=True)
    if resumen["errores"] > resumen["pedidos"] * 0.05:
        sys.exit(f"demasiados errores: {resumen['errores']} de {resumen['pedidos']}")
    return resumen


if __name__ == "__main__":
    main(sys.argv[1:])
