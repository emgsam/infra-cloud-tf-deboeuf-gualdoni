import json

import pandas as pd
import pytest

import train as cli
from ventas import datos as datos_mod
from ventas.datos import armar_compras, separar
import numpy as np

from ventas.modelo import (comparar_versiones, decidir, entrenar, historia_del_cliente,
                           predecir_historia, sugerir)


def test_tabla_de_compras(datos_sinteticos):
    lineas, productos = datos_sinteticos
    compras = armar_compras(lineas, productos)
    # una fila por cliente-mes, columnas 1/0 por producto base (T2 aguja agrupa 2 códigos)
    assert set(compras.tabla.columns) == {"Placa", "Montante", "Masilla", "T2 aguja", "Cinta"}
    assert compras.tabla.isin([0, 1]).all().all()
    assert compras.accesorios == ["Cinta", "Masilla", "T2 aguja"]
    assert compras.mapa_articulos["TOR-2"] == "T2 aguja"


def test_separacion_temporal(datos_sinteticos):
    compras = armar_compras(*datos_sinteticos)
    train, test, meses = separar(compras, "2026-04", meses_test=1)
    assert meses == ["2026-05"]
    assert compras.info.loc[train.index, "mes"].max() == pd.Period("2026-04", "M")
    with pytest.raises(ValueError, match="no hay 1 mes"):
        separar(compras, "2026-06")


def test_entrena_y_sugiere(datos_sinteticos):
    compras = armar_compras(*datos_sinteticos)
    train, test, _ = separar(compras, "2026-05")
    salida = entrenar(train, test, compras.accesorios, log=lambda *_: None)
    m = salida["resultado"]["metricas"]
    assert m["por_accesorio"]["Masilla"]["test"]["f1"] > 0.8
    assert "Masilla" in salida["bundle"]["confiables"]
    sugerencias = sugerir(salida["bundle"], {"Placa", "Montante"})
    assert sugerencias[0]["accesorio"] in {"Masilla", "T2 aguja"}
    assert sugerencias[0]["prioridad"] in {"Alta", "Media"}
    # lo que ya llevó no se sugiere
    assert all(s["accesorio"] != "Masilla" for s in sugerir(salida["bundle"], {"Placa", "Masilla"}))


def test_historia_del_cliente():
    # cliente 1: llevó A en 2 de sus 3 meses; cliente 2: en su único mes; cliente 3: nunca
    train = pd.DataFrame({"A": [1, 1, 0, 1, 0]}, index=list("abcde"))
    clientes = pd.Series([1, 1, 1, 2, 3], index=list("abcde"))
    regla = historia_del_cliente(train, clientes, ["A"])
    # al 2 le falta historia (1 solo mes) y el 4 es nuevo: a ninguno se le ofrece
    test_clientes = pd.Series([1, 2, 3, 4], index=list("wxyz"))
    assert list(predecir_historia(regla, test_clientes, "A")) == [1, 0, 0, 0]


def _cmp(dif, inf, sup):
    return {"diferencia": dif, "ic95_inf": inf, "ic95_sup": sup}


@pytest.mark.parametrize("f1,base,comparacion,esperado", [
    (0.60, 0.40, None, "activada"),
    (0.30, 0.40, None, "rechazada"),
    (0.55, 0.40, _cmp(-0.05, -0.09, 0.01), "activada"),   # cae, pero dentro del ruido
    (0.55, 0.40, _cmp(-0.05, -0.08, -0.02), "rechazada"),  # peor con evidencia
    (0.30, 0.40, _cmp(0.05, 0.02, 0.08), "rechazada"),     # mejor que la activa pero no que la base
])
def test_regla_de_activacion(f1, base, comparacion, esperado):
    assert decidir(f1, base, comparacion)[0] == esperado


def test_bootstrap_pareado():
    rng = np.random.default_rng(0)
    y = rng.integers(0, 2, 400)
    test = pd.DataFrame({"A": y})
    perfecta = {"A": y.copy()}
    ruidosa = {"A": np.where(rng.random(400) < 0.3, 1 - y, y)}
    # la misma versión contra sí misma: diferencia exactamente 0
    igual = comparar_versiones(test, perfecta, perfecta, n=200)
    assert igual["diferencia"] == 0 and igual["ic95_inf"] == 0 and igual["ic95_sup"] == 0
    # una versión claramente peor queda con todo el intervalo por debajo de 0
    peor = comparar_versiones(test, ruidosa, perfecta, n=200)
    assert peor["ic95_sup"] < 0
    assert decidir(0.7, 0.1, peor)[0] == "rechazada"


def test_ciclo_completo_versiona_y_activa(datos_sinteticos, tmp_path, monkeypatch):
    monkeypatch.setattr(cli, "cargar_lineas", lambda origen: datos_sinteticos)
    modelos = tmp_path / "modelos"
    args = ["--datos", "x", "--modelos", str(modelos), "--sin-busqueda"]

    m1 = cli.main([*args, "--mes-corte", "2026-04", "--version", "v1"])
    assert m1["resultado"] == "activada"
    assert json.loads((modelos / "active.json").read_text())["version"] == "v1"
    meta = json.loads((modelos / "v1" / "metadata.json").read_text())
    assert meta["meses_test"] == ["2026-05"] and "scikit-learn" in meta["librerias"]

    # la segunda versión se compara con la primera sobre su mismo mes de test
    m2 = cli.main([*args, "--mes-corte", "2026-05", "--version", "v2"])
    assert m2["version_anterior"] == "v1"
    assert m2["f1_version_anterior_test"] is not None
    assert set(m2["comparacion_con_activa"]) >= {"diferencia", "ic95_inf", "ic95_sup"}
    assert m2["metricas"]["f1_historia_test"] is not None
    assert (modelos / "v2" / "model.joblib").exists()
