import puntuar_mes
import train as cli
from ventas.datos import armar_compras


def test_corte_automatico_deja_meses_para_evaluar(datos_sinteticos):
    compras = armar_compras(*datos_sinteticos)
    ultimo = str(compras.info["mes"].max())
    corte = cli.corte_automatico(compras, meses_test=1)
    assert corte < ultimo
    assert cli.corte_automatico(compras, meses_test=2) < corte


def test_reentrenamiento_mensual_con_corte_auto(datos_sinteticos, tmp_path, monkeypatch):
    monkeypatch.setattr(cli, "cargar_lineas", lambda origen: datos_sinteticos)
    m = cli.main(["--datos", "x", "--modelos", str(tmp_path), "--sin-busqueda", "--mes-corte", "auto"])
    assert m["mes_corte"] != "auto"
    assert len(m["meses_test"]) == 1


def test_un_pedido_por_cliente_del_mes(datos_sinteticos):
    lineas, _ = datos_sinteticos
    mes, pedidos = puntuar_mes.armar_pedidos(lineas, "auto")
    seco = lineas[lineas["familia"] == puntuar_mes.FAMILIA_SECO]
    del_mes = seco[seco["fecha"].astype("datetime64[ns]").dt.to_period("M").astype(str) == mes]
    assert len(pedidos) == del_mes["cliente_id"].nunique()
    assert all(p["mes"] == mes and p["articulos"] for p in pedidos)


def test_puntuar_resume_errores(monkeypatch):
    respuestas = iter([(200, 0.05, [{"accesorio": "Masilla", "prioridad": "Alta"}]), (500, 0.01, [])])
    monkeypatch.setattr(puntuar_mes, "_enviar", lambda api, p: next(respuestas))
    r = puntuar_mes.puntuar("http://x", [{}, {}], paralelo=1)
    assert (r["ok"], r["errores"], r["sugerencias"]) == (1, 1, 1)
    assert r["top_accesorios"] == {"Masilla": 1}
