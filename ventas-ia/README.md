# ventas-ia · servicio de IA de ventas perdidas

Trabajo Final del Curso 2 ([diagramas de arquitectura](../docs/arquitectura.md), [despliegue en GKE](../docs/despliegue-gke.md)). Es el modelo del Trabajo Final del Curso 1 (Random Forest por accesorio)
convertido en dos servicios que comparten el paquete `ventas/`:

| Pieza | Imagen | Qué hace |
|---|---|---|
| `train.py` | `Dockerfile.trainer` | Ciclo de vida: entrenar → evaluar → versionar → guardar → registrar. Corre como Job |
| `puntuar_mes.py` | `Dockerfile.trainer` | Corrida de cierre de mes: manda todas las compras de un mes a `/predict` en paralelo. Es la carga real (y la del HPA) |
| `api.py` | `Dockerfile.api` | FastAPI: `/predict`, `/healthz`, `/metrics`, `/versions`, `/versions/{v}/activate`, `/sugerencias/{id}/seguimiento` |
| `ventas/datos.py` | | Carga el extracto y arma la tabla de compras cliente-mes (Etapa 1 de la notebook) |
| `ventas/modelo.py` | | Random Forest por accesorio, regresión logística, co-ocurrencia, historia del cliente, regla de activación, `sugerir()` |
| `ventas/almacen.py` | | Lee y escribe en una carpeta local o en `gs://` |
| `ventas/registro.py` | | Tablas de Postgres (con `seguimientos` y la vista `conversion_por_accesorio`) y escritura asíncrona |

## Cómo se versiona

Cada corrida del trainer guarda `<modelos>/vAAAAMMDD_HHMMSS/model.joblib` y `metadata.json`
(métricas en train y test, co-ocurrencia, historia del cliente, regresión logística, versión anterior, hiperparámetros por
accesorio, duración, versiones de librerías y SHA de git). Si la versión **supera a la línea base y no es
peor que la activa**, se escribe `<modelos>/active.json`. La línea base es la historia del cliente
(ofrecerle lo que llevó en al menos la mitad de sus meses anteriores, F1 0,33 con los datos reales), no la
co-ocurrencia (0,13), que es demasiado fácil de superar. "Peor" se decide con un bootstrap pareado
por compra: las dos versiones puntúan las mismas compras del mes de test, se remuestrean esas compras
1.000 veces y se calcula el intervalo del 95 % de la diferencia de F1 promedio. La nueva se rechaza
solo si todo el intervalo queda por debajo de 0. Una tolerancia fija (antes, 0,01) era menor que lo
que el F1 varía de un mes a otro con el mismo modelo. La API lee ese puntero al arrancar y cada `RELOAD_SECONDS`, así todas las
réplicas sirven la misma versión.

## Correrlo en local

Los datos no se suben a este repo: están en la carpeta `datos/` del repo del Trabajo Final del Curso 1 (github.com/emgsam/TP-introduccion-a-la-ia). Copiá `Export_seco_anonimizado.xlsx` y `productos.xlsx` a `datos/` en la raíz de este repo (está en `.gitignore`).

Con Docker Compose (Postgres + trainer + API):

```bash
cd ventas-ia
docker compose up -d postgres
docker compose run --rm trainer --mes-corte 2026-08    # unos 2 minutos
docker compose up -d api                               # http://localhost:8000/docs
```

Sin Docker:

```bash
cd ventas-ia
uv run --python 3.12 --with-requirements requirements-api.txt python train.py \
  --datos ../datos --modelos ./modelos --mes-corte 2026-08
MODELS_URI=./modelos uv run --python 3.12 --with-requirements requirements-api.txt python api.py
```

Opciones del trainer (también como variables de entorno `DATA_URI`, `MODELS_URI`, `MES_CORTE`, `MESES_TEST`, `SIN_BUSQUEDA`):

- `--mes-corte`: último mes de entrenamiento. El test es el mes siguiente (`--meses-test` para más). Con `auto` corta en el último mes que deja meses de test (lo usa el CronJob mensual).
- `--sin-busqueda`: usa los hiperparámetros globales del Curso 1 en vez de buscar por accesorio (de 2 minutos a 20 segundos).
- `DATABASE_URL`: si está, registra la corrida en `trainings` y `model_versions`.

## Ejemplo de `/predict`

```bash
curl -s -X POST localhost:8000/predict -H 'content-type: application/json' -d '{
  "cliente": 1001, "mes": "2026-09",
  "productos": ["Placa STD 12,5", "Montante 34", "Solera 35", "T2 aguja", "Masilla LPU"]}'
```

```json
{"version": "v20261110_174649", "cliente": 1001, "mes": "2026-09",
 "productos_reconocidos": ["Masilla LPU", "Montante 34", "Placa STD 12,5", "Solera 35", "T2 aguja"],
 "no_reconocidos": [],
 "sugerencias": [{"accesorio": "T1 aguja", "prob": 0.747, "prioridad": "Media"},
                 {"accesorio": "Cantonera metálica", "prob": 0.716, "prioridad": "Media"}],
 "latencia_ms": 52.8}
```

Cada sugerencia trae un `id`. Cuando el vendedor llama al cliente, registra el resultado
(`compro`, `no_le_interesa`, `ya_lo_tenia` o `no_contactado`):

```bash
curl -s -X POST localhost:8000/sugerencias/<id>/seguimiento -H 'content-type: application/json' \
  -d '{"resultado": "compro", "vendedor": "ana"}'
```

La vista `conversion_por_accesorio` cruza sugerencias y seguimientos y da la tasa de conversión por versión
y accesorio: con el tiempo muestra si las ventas perdidas que marcó el modelo eran reales.

También acepta `"articulos": [{"codigo": "DUR-319093", "cantidad": 10}]` con los códigos del ERP.

## Verificación contra la notebook

Con el mismo corte que la notebook (`--mes-corte 2026-06 --meses-test 3`) da F1 promedio 0,511,
regresión logística 0,320 y 11 de 20 accesorios confiables: los mismos números que los pasos 2.10 y
2.11 del Curso 1.

## Tests

```bash
cd ventas-ia && uv run --python 3.12 --with-requirements requirements-api.txt --with pytest --with httpx pytest -q
```
