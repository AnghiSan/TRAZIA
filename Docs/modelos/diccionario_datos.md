# TRAZIA - Diccionario de datos

| Dato | Valor |
|---|---|
| Proyecto | TRAZIA - Trazabilidad Inteligente de Abastecimientos |
| Version | 3.0 (generado automaticamente) |
| Fecha | 21/12/2026 23:50 |
| Responsables | Equipo TRAZIA (ver docs/README.md) |
| Fuente | Oracle, esquema TRAZIA_OWNER, consultado con deploy/generar_docs_bd.py |
| Proposito | Describir cada tabla y columna tal como existe en Oracle. |

No editar a mano: vuelva a ejecutar el script despues de cambiar la base.

## Tablas y filas

Conteo al 21/12/2026 23:50. Las cargas incluyen las 5 que agregan las pruebas si ya se ejecutaron (ver evidence/conteos_canonicos.txt).

| Tabla | Filas |
|---|---:|
| ALERTA | 1,114 |
| CARGA | 66,920 |
| COMBUSTIBLE | 3 |
| ESTACION | 20 |
| FUNCIONARIO | 62 |
| HISTORIAL | 71,365 |
| HUELLA_DIGITAL | 1,067 |
| MUNICIPIO | 9 |
| MV_CONSUMO_DIARIO_ESTACION | 8,831 |
| PERSONA | 1,067 |
| PROPIEDAD_VEHICULO | 1,506 |
| RECEPCION_COMBUSTIBLE | 468 |
| REGLA_DETECCION | 10 |
| SOLICITUD_DESBLOQUEO | 404 |
| SUBVENCION_COMBUSTIBLE | 3 |
| SURTIDOR | 57 |
| TIPO_ALERTA | 7 |
| TIPO_VEHICULO | 4 |
| VEHICULO | 1,506 |

### ALERTA

| Columna | Tipo | Nulo | Claves | Comentario |
|---|---|---|---|---|
| ID_ALERTA | NUMBER | no | PK |  |
| ID_CARGA | NUMBER | no | FK, UK |  |
| ID_REGLA | NUMBER | no | FK, UK |  |
| FECHA_HORA | TIMESTAMP(6) | no |  |  |
| VALOR_DETECTADO | NUMBER(10,2) | no |  |  |
| VALOR_UMBRAL | NUMBER(10,2) | no |  |  |
| DETALLE | VARCHAR2(400) | no |  |  |
| ESTADO | VARCHAR2(15) | no |  |  |
| ID_FUNCIONARIO_REVISOR | NUMBER | sí | FK |  |
| FECHA_REVISION | TIMESTAMP(6) | sí |  |  |
| OBSERVACION | VARCHAR2(400) | sí |  |  |

Reglas CHECK:

- `CK_ALERTA_ESTADO`: `estado IN ('PENDIENTE', 'EN_REVISION', 'ATENDIDA', 'DESCARTADA')`

### CARGA

| Columna | Tipo | Nulo | Claves | Comentario |
|---|---|---|---|---|
| ID_CARGA | NUMBER | no | PK |  |
| ID_VEHICULO | NUMBER | sí | FK |  |
| ID_PERSONA | NUMBER | no | FK |  |
| ID_SURTIDOR | NUMBER | no | FK |  |
| ID_SUBVENCION | NUMBER | no | FK |  |
| ID_FUNCIONARIO | NUMBER | no | FK |  |
| FECHA_HORA | TIMESTAMP(6) | no |  |  |
| CANTIDAD_LITROS | NUMBER(10,2) | no |  |  |
| METODO_VERIFICACION | VARCHAR2(15) | no |  |  |
| NRO_FACTURA | VARCHAR2(40) | no |  |  |
| ESTADO | VARCHAR2(15) | no |  |  |
| MOTIVO_ANULACION | VARCHAR2(250) | sí |  |  |
| TIPO_DESPACHO | VARCHAR2(10) | no |  |  |
| CANTIDAD_BIDONES | NUMBER(3) | sí |  |  |
| ID_HUELLA | NUMBER | no | FK |  |

Reglas CHECK:

- `CK_CARGA_CANTIDAD`: `cantidad_litros > 0`
- `CK_CARGA_ESTADO`: `estado IN ('VALIDA', 'ANULADA', 'BLOQUEADA')`
- `CK_CARGA_METODO`: `metodo_verificacion = 'HUELLA'`

### COMBUSTIBLE

| Columna | Tipo | Nulo | Claves | Comentario |
|---|---|---|---|---|
| ID_COMBUSTIBLE | NUMBER | no | PK |  |
| CODIGO | VARCHAR2(15) | no | UK |  |
| NOMBRE | VARCHAR2(60) | no |  |  |
| OCTANAJE | NUMBER(3) | sí |  |  |
| UNIDAD_MEDIDA | VARCHAR2(15) | no |  |  |
| DESCRIPCION | VARCHAR2(250) | sí |  |  |
| ESTADO | VARCHAR2(15) | no |  |  |

Reglas CHECK:

- `CK_COMBUSTIBLE_ESTADO`: `estado IN ('ACTIVO', 'INACTIVO')`

### ESTACION

| Columna | Tipo | Nulo | Claves | Comentario |
|---|---|---|---|---|
| ID_ESTACION | NUMBER | no | PK |  |
| CODIGO_ANH | VARCHAR2(25) | no | UK |  |
| NOMBRE | VARCHAR2(120) | no |  |  |
| RAZON_SOCIAL | VARCHAR2(150) | no |  |  |
| NIT | VARCHAR2(20) | no |  |  |
| DIRECCION | VARCHAR2(200) | no |  |  |
| ID_MUNICIPIO | NUMBER | no | FK |  |
| LATITUD | NUMBER(10,6) | no |  |  |
| LONGITUD | NUMBER(10,6) | no |  |  |
| TELEFONO | VARCHAR2(20) | sí |  |  |
| ESTADO | VARCHAR2(15) | no |  |  |
| FECHA_HABILITACION | DATE | no |  |  |

Reglas CHECK:

- `CK_ESTACION_ESTADO`: `estado IN ('ACTIVA', 'SUSPENDIDA', 'CLAUSURADA')`

### FUNCIONARIO

| Columna | Tipo | Nulo | Claves | Comentario |
|---|---|---|---|---|
| ID_FUNCIONARIO | NUMBER | no | PK |  |
| ID_PERSONA | NUMBER | no | FK |  |
| USUARIO | VARCHAR2(40) | no | UK |  |
| ROL | VARCHAR2(20) | no |  |  |
| INSTITUCION | VARCHAR2(60) | no |  |  |
| CARGO | VARCHAR2(80) | no |  |  |
| ID_ESTACION | NUMBER | sí | FK |  |
| ESTADO | VARCHAR2(15) | no |  |  |
| FECHA_ALTA | DATE | no |  |  |
| FECHA_BAJA | DATE | sí |  |  |

Reglas CHECK:

- `CK_FUNCIONARIO_ESTADO`: `estado IN ('ACTIVO', 'INACTIVO', 'SUSPENDIDO')`
- `CK_FUNCIONARIO_ROL`: `rol IN ('EMPLEADO', 'ESTACION', 'SUPERVISOR', 'AUDITORIA', 'DBA')`
- `CK_FUNCIONARIO_USUARIO`: `usuario = UPPER(usuario)`

### HISTORIAL

| Columna | Tipo | Nulo | Claves | Comentario |
|---|---|---|---|---|
| ID_HISTORIAL | NUMBER | no | PK |  |
| TABLA_AFECTADA | VARCHAR2(50) | no |  |  |
| ID_REGISTRO | NUMBER | no |  |  |
| OPERACION | VARCHAR2(10) | no |  |  |
| COLUMNA | VARCHAR2(50) | sí |  |  |
| VALOR_ANTERIOR | VARCHAR2(4000) | sí |  |  |
| VALOR_NUEVO | VARCHAR2(4000) | sí |  |  |
| ID_FUNCIONARIO | NUMBER | sí | FK |  |
| USUARIO_BD | VARCHAR2(50) | no |  |  |
| IP_ORIGEN | VARCHAR2(45) | sí |  |  |
| FECHA_HORA | TIMESTAMP(6) | no |  |  |
| FECHA_EVENTO | TIMESTAMP(6) | no |  |  |

Reglas CHECK:

- `CK_HISTORIAL_OPERACION`: `operacion IN ('INSERT', 'UPDATE', 'DELETE')`

### HUELLA_DIGITAL

| Columna | Tipo | Nulo | Claves | Comentario |
|---|---|---|---|---|
| ID_HUELLA | NUMBER | no | PK |  |
| ID_PERSONA | NUMBER | no | FK |  |
| DEDO | VARCHAR2(20) | no |  |  |
| PLANTILLA_HASH | VARCHAR2(256) | no | UK |  |
| ALGORITMO | VARCHAR2(30) | no |  |  |
| CALIDAD | NUMBER(3) | no |  |  |
| FECHA_REGISTRO | DATE | no |  |  |
| ESTADO | VARCHAR2(15) | no |  |  |

Reglas CHECK:

- `CK_HUELLA_CALIDAD`: `calidad BETWEEN 1 AND 100`
- `CK_HUELLA_ESTADO`: `estado IN ('ACTIVA', 'REVOCADA')`

### MUNICIPIO

| Columna | Tipo | Nulo | Claves | Comentario |
|---|---|---|---|---|
| ID_MUNICIPIO | NUMBER | no | PK |  |
| NOMBRE | VARCHAR2(100) | no | UK |  |
| DEPARTAMENTO | VARCHAR2(50) | no | UK |  |

### MV_CONSUMO_DIARIO_ESTACION

| Columna | Tipo | Nulo | Claves | Comentario |
|---|---|---|---|---|
| DIA | DATE | sí |  |  |
| ID_ESTACION | NUMBER | no |  |  |
| ID_COMBUSTIBLE | NUMBER | no |  |  |
| CARGAS | NUMBER | sí |  |  |
| LITROS_VALIDOS | NUMBER | sí |  |  |
| CARGAS_BLOQUEADAS | NUMBER | sí |  |  |
| CARGAS_BIDON | NUMBER | sí |  |  |
| VEHICULOS | NUMBER | sí |  |  |
| MONTO_SUBVENCION_BS | NUMBER | sí |  |  |

### PERSONA

| Columna | Tipo | Nulo | Claves | Comentario |
|---|---|---|---|---|
| ID_PERSONA | NUMBER | no | PK |  |
| CI | VARCHAR2(20) | no | UK |  |
| COMPLEMENTO | VARCHAR2(5) | sí | UK |  |
| EXPEDIDO | VARCHAR2(5) | no |  |  |
| NOMBRES | VARCHAR2(100) | no |  |  |
| APELLIDO_PATERNO | VARCHAR2(80) | no |  |  |
| APELLIDO_MATERNO | VARCHAR2(80) | sí |  |  |
| FECHA_NACIMIENTO | DATE | no |  |  |
| TELEFONO | VARCHAR2(20) | sí |  |  |
| EMAIL | VARCHAR2(120) | sí |  |  |
| DIRECCION | VARCHAR2(200) | sí |  |  |
| ID_MUNICIPIO | NUMBER | no | FK |  |
| ESTADO | VARCHAR2(15) | no |  |  |
| MOTIVO_BLOQUEO | VARCHAR2(250) | sí |  |  |
| FECHA_REGISTRO | DATE | no |  |  |
| CLAVE_PORTAL | VARCHAR2(200) | sí |  |  |

Reglas CHECK:

- `CK_PERSONA_ESTADO`: `estado IN ('ACTIVO', 'BLOQUEADO', 'INACTIVO')`

### PROPIEDAD_VEHICULO

| Columna | Tipo | Nulo | Claves | Comentario |
|---|---|---|---|---|
| ID_PROPIEDAD | NUMBER | no | PK |  |
| ID_PERSONA | NUMBER | no | FK |  |
| ID_VEHICULO | NUMBER | no | FK |  |
| FECHA_INICIO | DATE | no |  |  |
| FECHA_FIN | DATE | sí |  |  |
| DOCUMENTO_RESPALDO | VARCHAR2(100) | no |  |  |

Reglas CHECK:

- `CK_PROPIEDAD_FECHAS`: `fecha_fin IS NULL OR fecha_fin >= fecha_inicio`

### RECEPCION_COMBUSTIBLE

| Columna | Tipo | Nulo | Claves | Comentario |
|---|---|---|---|---|
| ID_RECEPCION | NUMBER | no | PK |  |
| ID_ESTACION | NUMBER | no | FK |  |
| ID_COMBUSTIBLE | NUMBER | no | FK |  |
| FECHA_HORA | TIMESTAMP(6) | no |  |  |
| CANTIDAD_LITROS | NUMBER(12,2) | no |  |  |
| NRO_GUIA | VARCHAR2(40) | no | UK |  |
| PLACA_CISTERNA | VARCHAR2(15) | sí |  |  |
| TIPO_REGISTRO | VARCHAR2(20) | no |  |  |

Reglas CHECK:

- `CK_RECEPCION_CANTIDAD`: `cantidad_litros >= 0`
- `CK_RECEPCION_TIPO`: `tipo_registro IN ('SALDO_INICIAL', 'RECEPCION', 'CONTEO_FISICO')`

### REGLA_DETECCION

| Columna | Tipo | Nulo | Claves | Comentario |
|---|---|---|---|---|
| ID_REGLA | NUMBER | no | PK |  |
| CODIGO | VARCHAR2(15) | no | UK |  |
| NOMBRE | VARCHAR2(100) | no |  |  |
| DESCRIPCION | VARCHAR2(300) | sí |  |  |
| ID_TIPO_ALERTA | NUMBER | no | FK |  |
| ID_TIPO_VEHICULO | NUMBER | sí | FK |  |
| AMBITO | VARCHAR2(15) | no |  |  |
| PARAMETRO | VARCHAR2(30) | no |  |  |
| VALOR_UMBRAL | NUMBER(10,2) | no |  |  |
| VENTANA_HORAS | NUMBER(5) | no |  |  |
| MARGEN_ERROR_PCT | NUMBER(5,2) | no |  |  |
| PRIORIDAD | NUMBER(2) | no |  |  |
| ACTIVA | CHAR(1) | no |  |  |
| FECHA_INICIO | DATE | no |  |  |
| FECHA_FIN | DATE | sí |  |  |

Reglas CHECK:

- `CK_REGLA_ACTIVA`: `activa IN ('S', 'N')`
- `CK_REGLA_AMBITO`: `ambito IN ('VEHICULO', 'PROPIETARIO')`

### SOLICITUD_DESBLOQUEO

| Columna | Tipo | Nulo | Claves | Comentario |
|---|---|---|---|---|
| ID_SOLICITUD | NUMBER | no | PK |  |
| ID_PERSONA | NUMBER | no | FK |  |
| ID_ALERTA | NUMBER | no | FK |  |
| ID_VEHICULO | NUMBER | sí | FK |  |
| FECHA_SOLICITUD | TIMESTAMP(6) | no |  |  |
| JUSTIFICACION | VARCHAR2(500) | no |  |  |
| ESTADO | VARCHAR2(15) | no |  |  |
| ID_FUNCIONARIO | NUMBER | sí | FK |  |
| FECHA_RESOLUCION | TIMESTAMP(6) | sí |  |  |
| RESPUESTA | VARCHAR2(400) | sí |  |  |

Reglas CHECK:

- `CK_SOLICITUD_ESTADO`: `estado IN ('PENDIENTE', 'APROBADA', 'RECHAZADA')`

### SUBVENCION_COMBUSTIBLE

| Columna | Tipo | Nulo | Claves | Comentario |
|---|---|---|---|---|
| ID_SUBVENCION | NUMBER | no | PK |  |
| ID_COMBUSTIBLE | NUMBER | no | FK, UK |  |
| FECHA_INICIO | DATE | no | UK |  |
| FECHA_FIN | DATE | sí |  |  |
| SEGMENTO | VARCHAR2(30) | no | UK |  |
| PRECIO_INTERNACIONAL | NUMBER(8,2) | no |  |  |
| PRECIO_VENTA | NUMBER(8,2) | no |  |  |
| MONTO_SUBVENCION | NUMBER(8,2) | sí |  |  |
| CUPO_MENSUAL_LITROS | NUMBER(10,2) | sí |  |  |
| DECRETO_REFERENCIA | VARCHAR2(50) | no |  |  |
| FECHA_REGISTRO | TIMESTAMP(6) | no |  |  |

Reglas CHECK:

- `CK_SUBV_PRECIOS`: `precio_internacional >= precio_venta AND precio_venta > 0`

### SURTIDOR

| Columna | Tipo | Nulo | Claves | Comentario |
|---|---|---|---|---|
| ID_SURTIDOR | NUMBER | no | PK |  |
| ID_ESTACION | NUMBER | no | FK, UK |  |
| NUMERO | NUMBER(3) | no | UK |  |
| LADO | VARCHAR2(10) | no | UK |  |
| ID_COMBUSTIBLE | NUMBER | no | FK |  |
| NRO_SERIE | VARCHAR2(40) | no | UK |  |
| ESTADO | VARCHAR2(15) | no |  |  |
| FECHA_INSTALACION | DATE | no |  |  |

Reglas CHECK:

- `CK_SURTIDOR_ESTADO`: `estado IN ('OPERATIVO', 'MANTENIMIENTO', 'FUERA_SERVICIO')`

### TIPO_ALERTA

| Columna | Tipo | Nulo | Claves | Comentario |
|---|---|---|---|---|
| ID_TIPO_ALERTA | NUMBER | no | PK |  |
| CODIGO | VARCHAR2(15) | no | UK |  |
| NOMBRE | VARCHAR2(80) | no |  |  |
| DESCRIPCION | VARCHAR2(250) | sí |  |  |
| NIVEL_RIESGO | VARCHAR2(15) | no |  |  |

Reglas CHECK:

- `CK_TIPO_ALERTA_RIESGO`: `nivel_riesgo IN ('BAJO', 'MEDIO', 'ALTO', 'CRITICO')`

### TIPO_VEHICULO

| Columna | Tipo | Nulo | Claves | Comentario |
|---|---|---|---|---|
| ID_TIPO_VEHICULO | NUMBER | no | PK |  |
| NOMBRE | VARCHAR2(60) | no | UK |  |
| CONSUMO_PROM_DIARIO | NUMBER(8,2) | no |  |  |
| CARGAS_SEMANA_NORMAL | NUMBER(3) | no |  |  |
| VOLUMEN_MAX_DIARIO | NUMBER(8,2) | no |  |  |
| DESCRIPCION | VARCHAR2(250) | sí |  |  |

Reglas CHECK:

- `CK_TV_VALORES`: `consumo_prom_diario > 0 AND cargas_semana_normal > 0 AND volumen_max_diario > 0`

### VEHICULO

| Columna | Tipo | Nulo | Claves | Comentario |
|---|---|---|---|---|
| ID_VEHICULO | NUMBER | no | PK |  |
| PLACA | VARCHAR2(15) | no | UK |  |
| CODIGO_RFID | VARCHAR2(50) | sí | UK |  |
| NRO_CHASIS | VARCHAR2(40) | no | UK |  |
| MARCA | VARCHAR2(50) | no |  |  |
| MODELO | VARCHAR2(50) | no |  |  |
| ANIO | NUMBER(4) | no |  |  |
| CILINDRADA | NUMBER(5) | no |  |  |
| COLOR | VARCHAR2(30) | sí |  |  |
| ID_TIPO_VEHICULO | NUMBER | no | FK |  |
| ID_COMBUSTIBLE | NUMBER | no | FK |  |
| CAPACIDAD_TANQUE | NUMBER(8,2) | no |  |  |
| USO | VARCHAR2(30) | no |  |  |
| ESTADO | VARCHAR2(15) | no |  |  |
| MOTIVO_BLOQUEO | VARCHAR2(250) | sí |  |  |
| FECHA_REGISTRO | DATE | no |  |  |

Reglas CHECK:

- `CK_VEHICULO_ESTADO`: `estado IN ('ACTIVO', 'BLOQUEADO', 'BAJA')`
- `CK_VEHICULO_TANQUE`: `capacidad_tanque > 0 AND cilindrada > 0`

## Nota: HISTORIAL es polimorfico

HISTORIAL.TABLA_AFECTADA + HISTORIAL.ID_REGISTRO apuntan a filas de distintas tablas (CARGA, ALERTA, PERSONA, VEHICULO, SOLICITUD_DESBLOQUEO, FUNCIONARIO, REGLA_DETECCION). Oracle no permite una FK hacia varias tablas, por eso no hay FK en esas columnas: la integridad la garantizan los triggers que escriben el historial, y tests/test_bd.py comprueba que ningun registro apunta a una fila inexistente.
