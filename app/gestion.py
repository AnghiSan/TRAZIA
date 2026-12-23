# -*- coding: utf-8 -*-
"""
Modulo de ADMINISTRACION de TRAZIA: altas, cambios de estado y listados de las
tablas que no tienen pantalla propia (catalogos, estaciones, surtidores,
huellas, recepciones, subvenciones, propiedad y reglas).
Cada modulo se describe con un diccionario; la pantalla se arma sola.
"""
import hashlib
from datetime import datetime

from db import ESQUEMA

DEPTOS = ["La Paz", "Cochabamba", "Santa Cruz", "Oruro", "Potosi", "Chuquisaca", "Tarija", "Beni", "Pando"]

OPC = {
    "municipio": "SELECT id_municipio, nombre || ' (' || departamento || ')' FROM municipio ORDER BY nombre",
    "combustible": "SELECT id_combustible, nombre FROM combustible WHERE estado = 'ACTIVO' ORDER BY nombre",
    "estacion": "SELECT id_estacion, nombre || ' - ' || codigo_anh FROM estacion ORDER BY nombre",
    "persona": "SELECT id_persona, ci || ' ' || expedido || ' - ' || nombres || ' ' || apellido_paterno FROM persona ORDER BY apellido_paterno",
    "vehiculo": "SELECT id_vehiculo, placa || ' - ' || marca || ' ' || modelo FROM vehiculo ORDER BY placa",
    "tipo_alerta": "SELECT id_tipo_alerta, codigo || ' - ' || nombre || ' (' || nivel_riesgo || ')' FROM tipo_alerta ORDER BY codigo",
    "tipo_vehiculo": "SELECT id_tipo_vehiculo, nombre FROM tipo_vehiculo ORDER BY nombre",
}

ADMIN = {"DBA"}
ADMIN_OP = {"DBA", "ESTACION"}


def sha(txt):
    return hashlib.sha256(txt.encode()).hexdigest()


def _transferir(f, cur, sesion):
    """Cambio de propietario (RN-02): cierra la propiedad vigente y abre la nueva."""
    cur.execute("""UPDATE propiedad_vehiculo SET fecha_fin = TRUNC(SYSDATE)
                    WHERE id_vehiculo = :v AND fecha_fin IS NULL""", {"v": f["id_vehiculo"]})
    cur.execute("""INSERT INTO propiedad_vehiculo (id_persona, id_vehiculo, fecha_inicio, documento_respaldo)
                   VALUES (:p, :v, TRUNC(SYSDATE), :d)""",
                {"p": f["id_persona"], "v": f["id_vehiculo"], "d": f["documento_respaldo"]})


def _huella(f, cur, sesion):
    """La huella se registra con el paquete pkg_registro (hash SHA-256 en Oracle)."""
    cur.callproc(ESQUEMA + ".pkg_registro.registrar_huella",
                 [f["id_persona"], f["dedo"], f["plantilla"], f["calidad"]])


MODULOS = {
    "municipios": {
        "rf": "RF-26",
        "titulo": "Municipios", "grupo": "Catálogos", "roles": ADMIN,
        "listar": "SELECT id_municipio, nombre, departamento FROM municipio ORDER BY departamento, nombre",
        "campos": [("nombre", "Nombre", "text", True, None),
                   ("departamento", "Departamento", "select", True, DEPTOS)],
        "insertar": "INSERT INTO municipio (nombre, departamento) VALUES (:nombre, :departamento)",
    },
    "combustibles": {
        "rf": "RF-26",
        "titulo": "Combustibles", "grupo": "Catálogos", "roles": ADMIN,
        "listar": "SELECT id_combustible, codigo, nombre, octanaje, unidad_medida, descripcion, estado FROM combustible ORDER BY codigo",
        "campos": [("codigo", "Código", "text", True, None), ("nombre", "Nombre", "text", True, None),
                   ("octanaje", "Octanaje", "number", False, None),
                   ("unidad_medida", "Unidad", "select", True, ["LITROS", "M3"]),
                   ("descripcion", "Descripción", "text", False, None)],
        "insertar": """INSERT INTO combustible (codigo, nombre, octanaje, unidad_medida, descripcion)
                       VALUES (UPPER(:codigo), :nombre, :octanaje, :unidad_medida, :descripcion)""",
        "acciones": [{"boton": "Cambiar", "sql": "UPDATE combustible SET estado = :estado WHERE id_combustible = :id",
                      "campos": [("estado", "Estado", "select", True, ["ACTIVO", "INACTIVO"])]}],
    },
    "tipos_vehiculo": {
        "rf": "RF-26",
        "titulo": "Tipos de vehículo", "grupo": "Catálogos", "roles": ADMIN,
        "listar": """SELECT id_tipo_vehiculo, nombre, consumo_prom_diario, cargas_semana_normal, volumen_max_diario, descripcion
                       FROM tipo_vehiculo ORDER BY nombre""",
        "campos": [("nombre", "Nombre", "text", True, None),
                   ("consumo_prom_diario", "Consumo promedio diario (L)", "number", True, None),
                   ("cargas_semana_normal", "Cargas por semana normales", "number", True, None),
                   ("volumen_max_diario", "Volumen máximo diario (L)", "number", True, None),
                   ("descripcion", "Descripción", "text", False, None)],
        "insertar": """INSERT INTO tipo_vehiculo (nombre, consumo_prom_diario, cargas_semana_normal, volumen_max_diario, descripcion)
                       VALUES (UPPER(:nombre), :consumo_prom_diario, :cargas_semana_normal, :volumen_max_diario, :descripcion)""",
        "acciones": [{"boton": "Actualizar", "sql": "UPDATE tipo_vehiculo SET volumen_max_diario = :volumen_max_diario WHERE id_tipo_vehiculo = :id",
                      "campos": [("volumen_max_diario", "Vol. máx.", "number", True, None)]}],
    },
    "tipos_alerta": {
        "rf": "RF-26",
        "titulo": "Tipos de alerta", "grupo": "Catálogos", "roles": ADMIN,
        "listar": "SELECT id_tipo_alerta, codigo, nombre, descripcion, nivel_riesgo FROM tipo_alerta ORDER BY codigo",
        "campos": [("codigo", "Código", "text", True, None), ("nombre", "Nombre", "text", True, None),
                   ("descripcion", "Descripción", "text", False, None),
                   ("nivel_riesgo", "Nivel de riesgo", "select", True, ["BAJO", "MEDIO", "ALTO", "CRITICO"])],
        "insertar": """INSERT INTO tipo_alerta (codigo, nombre, descripcion, nivel_riesgo)
                       VALUES (UPPER(:codigo), :nombre, :descripcion, :nivel_riesgo)""",
    },
    "estaciones": {
        "rf": "RF-06",
        "titulo": "Estaciones de servicio", "grupo": "Red de distribución", "roles": ADMIN,
        "listar": """SELECT e.id_estacion, e.codigo_anh, e.nombre, e.razon_social, e.nit, m.nombre AS municipio,
                            e.latitud, e.longitud, e.fecha_habilitacion, e.estado
                       FROM estacion e JOIN municipio m ON m.id_municipio = e.id_municipio ORDER BY e.nombre""",
        "campos": [("codigo_anh", "Código ANH", "text", True, None), ("nombre", "Nombre", "text", True, None),
                   ("razon_social", "Razón social", "text", True, None), ("nit", "NIT", "text", True, None),
                   ("direccion", "Dirección", "text", True, None),
                   ("id_municipio", "Municipio", "select", True, "municipio"),
                   ("latitud", "Latitud", "number", True, None), ("longitud", "Longitud", "number", True, None),
                   ("telefono", "Teléfono", "text", False, None)],
        "insertar": """INSERT INTO estacion (codigo_anh, nombre, razon_social, nit, direccion, id_municipio, latitud, longitud, telefono)
                       VALUES (UPPER(:codigo_anh), :nombre, :razon_social, :nit, :direccion, :id_municipio, :latitud, :longitud, :telefono)""",
        "acciones": [{"boton": "Cambiar", "sql": "UPDATE estacion SET estado = :estado WHERE id_estacion = :id",
                      "campos": [("estado", "Estado", "select", True, ["ACTIVA", "SUSPENDIDA", "CLAUSURADA"])]}],
    },
    "surtidores": {
        "rf": "RF-07",
        "titulo": "Surtidores", "grupo": "Red de distribución", "roles": ADMIN,
        "listar": """SELECT s.id_surtidor, e.nombre AS estacion, s.numero, s.lado, c.nombre AS combustible,
                            s.nro_serie, s.fecha_instalacion, s.estado
                       FROM surtidor s JOIN estacion e ON e.id_estacion = s.id_estacion
                       JOIN combustible c ON c.id_combustible = s.id_combustible ORDER BY e.nombre, s.numero, s.lado""",
        "campos": [("id_estacion", "Estación", "select", True, "estacion"), ("numero", "Número", "number", True, None),
                   ("lado", "Lado", "select", True, ["A", "B"]),
                   ("id_combustible", "Combustible", "select", True, "combustible"),
                   ("nro_serie", "N° de serie", "text", True, None)],
        "insertar": """INSERT INTO surtidor (id_estacion, numero, lado, id_combustible, nro_serie)
                       VALUES (:id_estacion, :numero, :lado, :id_combustible, UPPER(:nro_serie))""",
        "acciones": [{"boton": "Cambiar", "sql": "UPDATE surtidor SET estado = :estado WHERE id_surtidor = :id",
                      "campos": [("estado", "Estado", "select", True, ["OPERATIVO", "MANTENIMIENTO", "FUERA_SERVICIO"])]}],
    },
    "recepciones": {
        "rf": "RF-08, RF-09",
        "titulo": "Recepciones, saldo inicial y conteo físico", "grupo": "Red de distribución", "roles": ADMIN_OP,
        "listar": """SELECT r.id_recepcion, r.fecha_hora, e.nombre AS estacion, c.nombre AS combustible, r.cantidad_litros,
                            r.nro_guia, r.placa_cisterna, r.tipo_registro
                       FROM recepcion_combustible r JOIN estacion e ON e.id_estacion = r.id_estacion
                       JOIN combustible c ON c.id_combustible = r.id_combustible ORDER BY r.fecha_hora DESC""",
        "campos": [("id_estacion", "Estación", "select", True, "estacion"),
                   ("id_combustible", "Combustible", "select", True, "combustible"),
                   ("fecha_hora", "Fecha y hora", "datetime", True, None),
                   ("cantidad_litros", "Litros", "number", True, None),
                   ("nro_guia", "N° de guía o de acta", "text", True, None),
                   ("placa_cisterna", "Placa cisterna (solo en recepción)", "text", False, None),
                   ("tipo_registro", "Tipo", "select", True, ["RECEPCION", "SALDO_INICIAL", "CONTEO_FISICO"])],
        "insertar": """INSERT INTO recepcion_combustible (id_estacion, id_combustible, fecha_hora, cantidad_litros, nro_guia, placa_cisterna, tipo_registro)
                       VALUES (:id_estacion, :id_combustible, :fecha_hora, :cantidad_litros, UPPER(:nro_guia),
                               CASE WHEN :tipo_registro = 'RECEPCION' THEN UPPER(:placa_cisterna) END, :tipo_registro)""",
    },
    "subvenciones": {
        "rf": "RF-25",
        "titulo": "Subvenciones y precios", "grupo": "Subvención", "roles": ADMIN,
        "listar": """SELECT s.id_subvencion, c.nombre AS combustible, s.segmento, s.fecha_inicio, s.fecha_fin,
                            s.precio_internacional, s.precio_venta, s.monto_subvencion, s.cupo_mensual_litros, s.decreto_referencia
                       FROM subvencion_combustible s JOIN combustible c ON c.id_combustible = s.id_combustible
                      ORDER BY c.nombre, s.fecha_inicio DESC""",
        "campos": [("id_combustible", "Combustible", "select", True, "combustible"),
                   ("segmento", "Segmento", "text", True, None),
                   ("fecha_inicio", "Fecha inicio", "date", True, None),
                   ("fecha_fin", "Fecha fin (opcional)", "date", False, None),
                   ("precio_internacional", "Precio internacional (Bs/L)", "number", True, None),
                   ("precio_venta", "Precio de venta (Bs/L)", "number", True, None),
                   ("cupo_mensual_litros", "Cupo mensual (L)", "number", False, None),
                   ("decreto_referencia", "Decreto", "text", True, None)],
        "defaults": {"segmento": "GENERAL"},
        "insertar": """INSERT INTO subvencion_combustible (id_combustible, segmento, fecha_inicio, fecha_fin, precio_internacional,
                                                           precio_venta, cupo_mensual_litros, decreto_referencia)
                       VALUES (:id_combustible, UPPER(:segmento), :fecha_inicio, :fecha_fin, :precio_internacional,
                               :precio_venta, :cupo_mensual_litros, :decreto_referencia)""",
        "acciones": [{"boton": "Cerrar vigencia", "sql": "UPDATE subvencion_combustible SET fecha_fin = :fecha_fin WHERE id_subvencion = :id",
                      "campos": [("fecha_fin", "Fecha fin", "date", True, None)]}],
    },
    "propiedad": {
        "rf": "RF-04",
        "titulo": "Propiedad de vehículos", "grupo": "Actores", "roles": ADMIN_OP,
        "listar": """SELECT pv.id_propiedad, v.placa, p.ci, p.nombres || ' ' || p.apellido_paterno AS propietario,
                            pv.fecha_inicio, pv.fecha_fin, pv.documento_respaldo,
                            CASE WHEN pv.fecha_fin IS NULL THEN 'VIGENTE' ELSE 'HISTORICO' END AS estado
                       FROM propiedad_vehiculo pv JOIN vehiculo v ON v.id_vehiculo = pv.id_vehiculo
                       JOIN persona p ON p.id_persona = pv.id_persona ORDER BY v.placa, pv.fecha_inicio DESC""",
        "titulo_form": "Transferir vehículo a un nuevo propietario",
        "campos": [("id_vehiculo", "Vehículo", "select", True, "vehiculo"),
                   ("id_persona", "Nuevo propietario", "select", True, "persona"),
                   ("documento_respaldo", "Documento de respaldo", "text", True, None)],
        "insertar": _transferir,
    },
    "huellas": {
        "rf": "RF-02",
        "titulo": "Huellas digitales", "grupo": "Actores", "roles": ADMIN_OP,
        "listar": """SELECT h.id_huella, p.ci, p.nombres || ' ' || p.apellido_paterno AS persona, h.dedo,
                            SUBSTR(h.plantilla_hash, 1, 16) || '...' AS plantilla_hash, h.algoritmo, h.calidad,
                            h.fecha_registro, h.estado
                       FROM huella_digital h JOIN persona p ON p.id_persona = h.id_persona ORDER BY p.apellido_paterno, h.dedo""",
        "titulo_form": "Registrar huella (la base guarda solo el hash; la huella anterior del mismo dedo queda REVOCADA)",
        "campos": [("id_persona", "Persona", "select", True, "persona"),
                   ("dedo", "Dedo", "select", True, ["PULGAR_DER", "INDICE_DER", "MEDIO_DER", "PULGAR_IZQ", "INDICE_IZQ", "MEDIO_IZQ"]),
                   ("plantilla", "Lectura del escáner", "password", True, None),
                   ("calidad", "Calidad (1-100)", "number", True, None)],
        "insertar": _huella,
    },
}


def convertir(campos, form):
    """Convierte los valores del formulario al tipo de cada campo."""
    out = {}
    for nombre, etiqueta, tipo, req, _ in campos:
        v = (form.get(nombre) or "").strip()
        if not v:
            if req:
                raise ValueError(f"El campo '{etiqueta}' es obligatorio.")
            out[nombre] = None
            continue
        if tipo == "number":
            try:
                out[nombre] = float(v) if "." in v or "," in v else int(v)
            except ValueError:
                out[nombre] = float(v.replace(",", "."))
        elif tipo == "date":
            out[nombre] = datetime.strptime(v, "%Y-%m-%d")
        elif tipo == "datetime":
            out[nombre] = datetime.strptime(v, "%Y-%m-%dT%H:%M")
        elif tipo == "select" and isinstance(_, str):
            out[nombre] = int(v)
        else:
            out[nombre] = v
    return out
