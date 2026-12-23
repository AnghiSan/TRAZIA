# -*- coding: utf-8 -*-
"""
Los 12 indicadores (KPI) del tablero de TRAZIA, 3 por integrante del equipo.
Cada KPI lee una vista vw_kpiNN_* de la base (database/05_analitica.sql), de modo que
la logica del calculo esta en Oracle y se puede revisar con SQL.
"""
import os
from datetime import date, timedelta

from db import consultar

# Responsable de cada grupo de 3 KPI: su nombre real se pone en .env (TRAZIA_INTEGRANTE_1 ... _4).
# Si no esta, se muestra "Integrante N".
INTEGRANTES = [
    (n, os.environ.get(f"TRAZIA_INTEGRANTE_{n}") or f"Integrante {n}", area, codigos)
    for n, area, codigos in (
        (1, "Base de datos Oracle", ["K01", "K02", "K03"]),
        (2, "Infraestructura", ["K04", "K05", "K06"]),
        (3, "Aplicación y seguridad", ["K07", "K08", "K09"]),
        (4, "Datos e inteligencia de negocio", ["K10", "K11", "K12"]),
    )
]

# Que decision concreta permite tomar cada indicador (la ficha completa esta en docs/analitica/)
DECISION = {
    "K01": "Si un tipo de vehículo supera el 120 % de lo esperado, revisar su umbral RD-01 o auditar sus cargas.",
    "K02": "Los vehículos listados se revisan uno por uno: posible trasvase o venta del combustible.",
    "K03": "Ajustar el consumo esperado por cilindrada si los valores reales se alejan del promedio.",
    "K04": "Faltante mayor al 1 %: inspección del tanque, del surtidor o de las recepciones de esa estación.",
    "K05": "Reasignar personal o surtidores a las estaciones con más cargas por día.",
    "K06": "Menos de 7 días de stock: programar una recepción de cisterna para esa estación.",
    "K07": "Una subida semanal sostenida indica circuitos de reventa: reforzar la regla RD-02.",
    "K08": "Si los dueños de 3 o más vehículos concentran mucho consumo, auditar esas flotas.",
    "K09": "Si el tiempo de respuesta sube, el supervisor debe priorizar las solicitudes pendientes.",
    "K10": "Una regla con demasiadas alertas puede tener un umbral mal calibrado (falsos positivos).",
    "K11": "Planificar turnos y reforzar el control en las horas pico.",
    "K12": "Muchas alertas PENDIENTE o tiempos largos: asignar más supervisión a la revisión.",
}

FICHAS = {
    "K01": ("Consumo esperado vs real", "vw_kpi01_esperado_real",
            "Litros reales de los últimos 30 días frente a lo esperado (consumo diario del tipo × 30)."),
    "K02": ("Cargas de más de 2 tanques en 24 h", "vw_kpi02_doble_tanque",
            "Vehículos que intentaron cargar más del doble de su tanque en una ventana de 24 horas."),
    "K03": ("Consumo según cilindrada", "vw_kpi03_consumo_cilindrada",
            "Litros por vehículo y por mes según el rango de cilindrada."),
    "K04": ("Balance volumétrico", "vw_kpi04_balance_volumetrico",
            "Ingresos (saldo inicial + recepciones) menos despachos, comparado con el último conteo físico."),
    "K05": ("Rendimiento por estación", "vw_kpi05_rendimiento_estacion",
            "Cargas y litros por día de cada estación en los últimos 30 días (vista materializada)."),
    "K06": ("Autonomía de combustible", "vw_kpi06_autonomia",
            "Días de stock que quedan al ritmo de despacho de los últimos 14 días."),
    "K07": ("Carga cruzada entre estaciones", "vw_kpi07_carga_cruzada",
            "Vehículos que cargan en 2 o más estaciones el mismo día, por semana."),
    "K08": ("Concentración por propietario", "vw_kpi08_concentracion",
            "Parte del consumo de 180 días según cuántos vehículos tiene cada propietario."),
    "K09": ("Atención de solicitudes de desbloqueo", "vw_kpi09_atencion_solicitudes",
            "Sustituye a «calidad / reclamos», que no tiene datos en el modelo: solicitudes del portal y tiempo de respuesta."),
    "K10": ("Anomalías por regla y severidad", "vw_kpi10_anomalias_regla",
            "Alertas generadas por cada regla del motor, con su nivel de riesgo."),
    "K11": ("Comportamiento horario y semanal", "vw_kpi11_horario",
            "Cargas por hora del día y día de la semana."),
    "K12": ("Gestión de alertas", "vw_kpi12_gestion_alertas",
            "Alertas por estado, horas promedio hasta su revisión y vehículos o personas reincidentes."),
}

ORDEN = {
    "K01": "ORDER BY tipo_vehiculo", "K02": "ORDER BY tipo_vehiculo", "K03": "ORDER BY orden",
    "K04": "ORDER BY estacion, combustible", "K05": "ORDER BY litros_30d DESC NULLS LAST",
    "K06": "ORDER BY dias_autonomia NULLS LAST", "K07": "ORDER BY semana DESC FETCH FIRST 12 ROWS ONLY",
    "K08": "ORDER BY orden", "K09": "ORDER BY mes", "K10": "ORDER BY alertas DESC",
    "K11": "ORDER BY dia_num, hora", "K12": "ORDER BY alertas DESC",
}


def leer(codigo):
    titulo, vista, nota = FICHAS[codigo]
    cols, filas = consultar(f"SELECT * FROM {vista} {ORDEN[codigo]}")
    return {"codigo": codigo, "titulo": titulo, "vista": vista, "nota": nota, "cols": cols, "filas": filas,
            "d": [dict(zip([c.lower().replace(" ", "_") for c in cols], f)) for f in filas]}


def todos():
    k = {c: leer(c) for c in FICHAS}
    # cifras principales de cada KPI
    d = k["K01"]["d"]
    re_ = sum(x["litros_reales"] or 0 for x in d)
    es_ = sum(x["litros_esperados"] or 0 for x in d)
    k["K01"]["cifra"] = f"{(100 * re_ / es_) if es_ else 0:.0f}%"
    k["K01"]["sub"] = "del consumo esperado"
    d = k["K02"]["d"]
    k["K02"]["cifra"] = f"{sum(x['vehiculos_doble_tanque'] or 0 for x in d):,}"
    k["K02"]["sub"] = f"de {sum(x['vehiculos_con_cargas'] or 0 for x in d):,} vehículos"
    d = k["K03"]["d"]
    mx = max(d, key=lambda x: x["litros_vehiculo_mes"] or 0) if d else None
    k["K03"]["cifra"] = f"{mx['litros_vehiculo_mes']:,.0f} L" if mx else "-"
    k["K03"]["sub"] = f"por vehículo al mes en {mx['rango_cilindrada']}" if mx else ""
    d = k["K04"]["d"]
    falt = [x for x in d if x["diferencia_pct_despacho"] is not None and x["diferencia_pct_despacho"] < -1]
    k["K04"]["cifra"] = str(len(falt))
    k["K04"]["sub"] = "tanques con faltante mayor al 1% del despacho"
    d = k["K05"]["d"]
    k["K05"]["cifra"] = f"{sum(x['cargas_por_dia'] or 0 for x in d):,.0f}"
    k["K05"]["sub"] = "cargas por día en la red"
    d = [x for x in k["K06"]["d"] if x["dias_autonomia"] is not None]
    k["K06"]["cifra"] = str(sum(1 for x in d if x["dias_autonomia"] < 7))
    k["K06"]["sub"] = "tanques con menos de 7 días de stock"
    # la semana en curso esta incompleta (pocos datos): se usa la ultima semana completa
    lunes = date.today() - timedelta(days=date.today().weekday())
    d = [x for x in k["K07"]["d"] if x["semana"].date() < lunes]
    k["K07"]["cifra"] = f"{d[0]['pct_cruzada']:.2f}%" if d else "-"
    k["K07"]["sub"] = "de vehículos con carga cruzada (última semana completa)"
    d = k["K08"]["d"]
    k["K08"]["cifra"] = f"{sum(x['pct_litros'] or 0 for x in d if (x['orden'] or 0) >= 3):.1f}%"
    k["K08"]["sub"] = "de los litros van a dueños de 3+ vehículos"
    d = k["K09"]["d"]
    tot = sum(x["solicitudes"] or 0 for x in d)
    hrs = [x["horas_promedio_respuesta"] for x in d if x["horas_promedio_respuesta"] is not None]
    k["K09"]["cifra"] = f"{sum(hrs) / len(hrs):.0f} h" if hrs else "-"
    k["K09"]["sub"] = f"respuesta promedio · {tot:,} solicitudes"
    d = k["K10"]["d"]
    k["K10"]["cifra"] = f"{sum(x['alertas'] or 0 for x in d):,}"
    k["K10"]["sub"] = f"alertas · {sum(x['alertas_30d'] or 0 for x in d):,} en 30 días"
    d = k["K11"]["d"]
    por_hora = {}
    for x in d:
        por_hora[x["hora"]] = por_hora.get(x["hora"], 0) + (x["cargas"] or 0)
    pico = max(por_hora, key=por_hora.get) if por_hora else None
    k["K11"]["cifra"] = f"{pico}:00" if pico is not None else "-"
    k["K11"]["sub"] = "hora pico de cargas"
    k["K11"]["por_hora"] = [(f"{h:02d}", por_hora.get(h, 0)) for h in range(24)]
    dias = {}
    for x in d:
        dias.setdefault((x["dia_num"], x["dia"]), 0)
        dias[(x["dia_num"], x["dia"])] += x["cargas"] or 0
    k["K11"]["por_dia"] = [(n, v) for (_, n), v in sorted(dias.items())]
    d = k["K12"]["d"]
    abiertas = sum(x["alertas"] or 0 for x in d if x["estado"] in ("PENDIENTE", "EN_REVISION"))
    k["K12"]["cifra"] = f"{abiertas:,}"
    k["K12"]["sub"] = "alertas abiertas"
    # barras de cada KPI: (etiqueta, valor, texto del valor)
    def bar(c, etq, val, fmt="{:,.0f}", n=8, filtro=None):
        filas = [x for x in k[c]["d"] if x.get(val) is not None and (filtro is None or filtro(x))][:n]
        k[c]["barras"] = [(etq(x) if callable(etq) else x[etq], float(x[val]), fmt.format(x[val])) for x in filas]
    bar("K01", "tipo_vehiculo", "pct_real_vs_esperado", "{:,.0f}%")
    bar("K02", "tipo_vehiculo", "vehiculos_doble_tanque")
    bar("K03", "rango_cilindrada", "litros_vehiculo_mes", "{:,.0f} L")
    bar("K04", lambda x: f"{x['estacion']} · {x['combustible']}", "diferencia_pct_despacho", "{:,.2f}%", 8,
        lambda x: (x["diferencia_pct_despacho"] or 0) < 0)
    k["K04"]["barras"] = sorted(((e, abs(v), t) for e, v, t in k["K04"]["barras"]), key=lambda b: -b[1])
    bar("K05", "estacion", "litros_por_dia", "{:,.0f} L")
    bar("K06", lambda x: f"{x['estacion']} · {x['combustible']}", "dias_autonomia", "{:,.1f} d")
    bar("K07", lambda x: x["semana"].strftime("%d/%m"), "pct_cruzada", "{:,.1f}%", 12)
    k["K07"]["barras"].reverse()
    bar("K08", "grupo", "pct_litros", "{:,.1f}%")
    bar("K09", lambda x: x["mes"].strftime("%m/%Y"), "solicitudes", "{:,.0f}", 12)
    bar("K10", lambda x: f"{x['codigo']} · {x['nivel_riesgo']}", "alertas", "{:,.0f}", 12)
    k["K11"]["barras"] = [(h, float(v), f"{v:,}") for h, v in k["K11"]["por_hora"]]
    bar("K12", "estado", "alertas")
    return k
