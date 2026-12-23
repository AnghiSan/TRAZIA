# TRAZIA - Modelo conceptual, modelo lógico y normalización

| Dato | Valor |
|---|---|
| Proyecto | TRAZIA - Trazabilidad Inteligente de Abastecimientos |
| Documento | Modelo conceptual (E-R por dominio), modelo lógico y normalización 1FN → 3FN |
| Versión | 3.0 |
| Fecha | 21/12/2026 |
| Responsable | Integrante 1 (Base de datos Oracle) |
| Relacionados | `modelo_fisico.md` y `diccionario_datos.md` (generados desde Oracle con `deploy/generar_docs_bd.py`) |

## Historial de cambios

| Versión | Fecha | Cambio |
|---|---|---|
| 2.0 | 16/12/2026 | Diagrama E-R único generado de las FK |
| 3.0 | 21/12/2026 | E-R separado por dominio con atributos; modelo lógico; normalización paso a paso; correcciones de la auditoría (fecha_evento, placa_cisterna opcional, sin clave_hash) |

## Contenido

1. Modelo conceptual por dominio
2. Modelo lógico (relaciones)
3. Normalización paso a paso
4. Decisiones de diseño
5. Correcciones aplicadas en la versión 3.0

## 1. Modelo conceptual por dominio

El modelo tiene 18 tablas de negocio más la vista materializada `MV_CONSUMO_DIARIO_ESTACION`. Se separa
en 4 dominios para que cada diagrama se pueda leer. Los atributos completos, con tipo y clave, están en
`modelo_fisico.md` (diagramas generados desde Oracle).

### Dominio 1: personas, huellas y vehículos

```mermaid
erDiagram
    MUNICIPIO ||--o{ PERSONA : "vive en"
    PERSONA ||--o{ HUELLA_DIGITAL : "registra"
    PERSONA ||--o{ PROPIEDAD_VEHICULO : "es dueña"
    VEHICULO ||--o{ PROPIEDAD_VEHICULO : "pertenece"
    TIPO_VEHICULO ||--o{ VEHICULO : "clasifica"
    PERSONA { number id_persona PK
              varchar2 ci UK
              date fecha_nacimiento
              varchar2 estado
              varchar2 clave_portal }
    HUELLA_DIGITAL { number id_huella PK
                     number id_persona FK
                     varchar2 dedo
                     varchar2 plantilla_hash UK }
    VEHICULO { number id_vehiculo PK
               varchar2 placa UK
               number capacidad_tanque
               number id_tipo_vehiculo FK
               varchar2 estado }
    PROPIEDAD_VEHICULO { number id_propiedad PK
                         number id_vehiculo FK
                         number id_persona FK
                         date fecha_inicio
                         date fecha_fin }
    TIPO_VEHICULO { number id_tipo_vehiculo PK
                    varchar2 nombre
                    number consumo_prom_diario }
```

### Dominio 2: red de estaciones, combustible e inventario

```mermaid
erDiagram
    MUNICIPIO ||--o{ ESTACION : "ubica"
    ESTACION ||--o{ SURTIDOR : "tiene"
    COMBUSTIBLE ||--o{ SURTIDOR : "despacha"
    ESTACION ||--o{ RECEPCION_COMBUSTIBLE : "recibe"
    COMBUSTIBLE ||--o{ RECEPCION_COMBUSTIBLE : "de"
    COMBUSTIBLE ||--o{ SUBVENCION_COMBUSTIBLE : "precio"
    ESTACION ||--o{ FUNCIONARIO : "emplea"
    ESTACION { number id_estacion PK
               varchar2 nombre
               number latitud
               number longitud }
    RECEPCION_COMBUSTIBLE { number id_recepcion PK
                            varchar2 tipo_registro
                            varchar2 nro_guia UK
                            varchar2 placa_cisterna
                            number cantidad_litros }
    FUNCIONARIO { number id_funcionario PK
                  varchar2 usuario UK
                  varchar2 rol
                  number id_estacion FK }
```

### Dominio 3: operación, detección y desbloqueo

```mermaid
erDiagram
    VEHICULO ||--o{ CARGA : "recibe"
    PERSONA ||--o{ CARGA : "carga"
    HUELLA_DIGITAL ||--o{ CARGA : "verifica"
    SURTIDOR ||--o{ CARGA : "despacha"
    FUNCIONARIO ||--o{ CARGA : "registra"
    SUBVENCION_COMBUSTIBLE ||--o{ CARGA : "precio vigente"
    CARGA ||--o{ ALERTA : "genera"
    REGLA_DETECCION ||--o{ ALERTA : "dispara"
    TIPO_ALERTA ||--o{ REGLA_DETECCION : "clasifica"
    ALERTA ||--o{ SOLICITUD_DESBLOQUEO : "motiva"
    PERSONA ||--o{ SOLICITUD_DESBLOQUEO : "pide"
    FUNCIONARIO ||--o{ SOLICITUD_DESBLOQUEO : "resuelve"
    CARGA { number id_carga PK
            timestamp fecha_hora
            number cantidad_litros
            varchar2 tipo_despacho
            varchar2 estado }
    ALERTA { number id_alerta PK
             number id_carga FK
             number id_regla FK
             varchar2 estado
             timestamp fecha_revision }
    SOLICITUD_DESBLOQUEO { number id_solicitud PK
                           number id_alerta FK
                           varchar2 estado
                           timestamp fecha_solicitud
                           timestamp fecha_resolucion }
```

### Dominio 4: auditoría de negocio

```mermaid
erDiagram
    FUNCIONARIO ||--o{ HISTORIAL : "hizo el cambio"
    HISTORIAL { number id_historial PK
                varchar2 tabla_afectada
                number id_registro
                varchar2 operacion
                timestamp fecha_evento
                timestamp fecha_hora
                varchar2 usuario_bd }
```

`HISTORIAL` es **polimórfico**: `tabla_afectada` + `id_registro` apuntan a filas de 7 tablas distintas.
Oracle no admite una FK hacia varias tablas; la integridad la garantizan los triggers de auditoría, que son
los únicos que escriben en `HISTORIAL` (es inmutable: `trg_historial_inmutable` impide UPDATE y DELETE), y
la prueba «ningún registro apunta a una fila que no existe» de `tests/test_bd.py`.

## 2. Modelo lógico

Notación: **negrita = PK**, *cursiva = FK*. Lista generada del diccionario de datos (coincide con Oracle).

- MUNICIPIO(**id_municipio**, nombre, departamento)
- PERSONA(**id_persona**, ci, complemento, expedido, nombres, apellido_paterno, apellido_materno, fecha_nacimiento, telefono, email, direccion, *id_municipio*, estado, motivo_bloqueo, fecha_registro, clave_portal)
- HUELLA_DIGITAL(**id_huella**, *id_persona*, dedo, plantilla_hash, algoritmo, calidad, fecha_registro, estado)
- TIPO_VEHICULO(**id_tipo_vehiculo**, nombre, consumo_prom_diario, cargas_semana_normal, volumen_max_diario, descripcion)
- VEHICULO(**id_vehiculo**, placa, codigo_rfid, nro_chasis, marca, modelo, anio, cilindrada, color, *id_tipo_vehiculo*, *id_combustible*, capacidad_tanque, uso, estado, motivo_bloqueo, fecha_registro)
- PROPIEDAD_VEHICULO(**id_propiedad**, *id_persona*, *id_vehiculo*, fecha_inicio, fecha_fin, documento_respaldo)
- COMBUSTIBLE(**id_combustible**, codigo, nombre, octanaje, unidad_medida, descripcion, estado)
- SUBVENCION_COMBUSTIBLE(**id_subvencion**, *id_combustible*, fecha_inicio, fecha_fin, segmento, precio_internacional, precio_venta, monto_subvencion, cupo_mensual_litros, decreto_referencia, fecha_registro)
- ESTACION(**id_estacion**, codigo_anh, nombre, razon_social, nit, direccion, *id_municipio*, latitud, longitud, telefono, estado, fecha_habilitacion)
- SURTIDOR(**id_surtidor**, *id_estacion*, numero, lado, *id_combustible*, nro_serie, estado, fecha_instalacion)
- FUNCIONARIO(**id_funcionario**, *id_persona*, usuario, rol, institucion, cargo, *id_estacion*, estado, fecha_alta, fecha_baja)
- RECEPCION_COMBUSTIBLE(**id_recepcion**, *id_estacion*, *id_combustible*, fecha_hora, cantidad_litros, nro_guia, placa_cisterna, tipo_registro)
- CARGA(**id_carga**, *id_vehiculo*, *id_persona*, *id_surtidor*, *id_subvencion*, *id_funcionario*, fecha_hora, cantidad_litros, metodo_verificacion, nro_factura, estado, motivo_anulacion, tipo_despacho, cantidad_bidones, *id_huella*)
- TIPO_ALERTA(**id_tipo_alerta**, codigo, nombre, descripcion, nivel_riesgo)
- REGLA_DETECCION(**id_regla**, codigo, nombre, descripcion, *id_tipo_alerta*, *id_tipo_vehiculo*, ambito, parametro, valor_umbral, ventana_horas, margen_error_pct, prioridad, activa, fecha_inicio, fecha_fin)
- ALERTA(**id_alerta**, *id_carga*, *id_regla*, fecha_hora, valor_detectado, valor_umbral, detalle, estado, *id_funcionario_revisor*, fecha_revision, observacion)
- SOLICITUD_DESBLOQUEO(**id_solicitud**, *id_persona*, *id_alerta*, *id_vehiculo*, fecha_solicitud, justificacion, estado, *id_funcionario*, fecha_resolucion, respuesta)
- HISTORIAL(**id_historial**, tabla_afectada, id_registro, operacion, columna, valor_anterior, valor_nuevo, *id_funcionario*, usuario_bd, ip_origen, fecha_hora, fecha_evento)

Los nombres exactos de todas las columnas, sus tipos y sus restricciones están en `diccionario_datos.md`
(generado desde Oracle: es la fuente de verdad).

## 3. Normalización paso a paso

Se parte de la planilla que hoy usan las estaciones (una fila por carga):

| fecha | estación | municipio | surtidor | combustible | precio | placa | marca | tipo | tanque | CI | nombre | celular | litros | alerta |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| 01/12 08:10 | Sopocachi | La Paz | 2 | Especial | 3,74 | 2345-ABC | Toyota | Automóvil | 45 | 4876512 | J. Mamani | 7xxxxxxx | 30 | — |
| 01/12 12:40 | Sopocachi | La Paz | 2 | Especial | 3,74 | 2345-ABC | Toyota | Automóvil | 45 | 4876512 | J. Mamani | 7xxxxxxx | 25 | RD-03, RD-01 |

### Primera forma normal (1FN)

Problema: la columna «alerta» tiene **varios valores** (RD-03, RD-01) y el nombre junta nombres y apellidos.

Solución: valores atómicos y un grupo repetido separado.

- CARGA_1FN(fecha, estación, municipio, surtidor, combustible, precio, placa, marca, tipo, tanque, CI, nombres, apellido_paterno, celular, litros) con clave (placa, fecha).
- ALERTA_1FN(placa, fecha, código_regla) con clave (placa, fecha, código_regla).

### Segunda forma normal (2FN)

Problema: con la clave compuesta (placa, fecha) hay **dependencias parciales**: marca, tipo y tanque
dependen solo de la placa; nombre y celular solo del CI.

Solución: separar lo que depende de una parte de la clave y dar a la carga una clave propia (`id_carga`).

- VEHICULO(placa, marca, tipo, tanque)
- PERSONA(CI, nombres, apellido_paterno, celular)
- CARGA(id_carga, fecha, *placa*, *CI*, estación, municipio, surtidor, combustible, precio, litros)
- ALERTA(id_alerta, *id_carga*, código_regla)

### Tercera forma normal (3FN)

Problema: **dependencias transitivas**: en CARGA, municipio depende de estación; combustible depende del
surtidor; precio depende del combustible y de la fecha. En VEHICULO, el consumo esperado depende del tipo.

Solución:

- ESTACION(id_estacion, nombre, *id_municipio*) y MUNICIPIO(id_municipio, nombre)
- SURTIDOR(id_surtidor, *id_estacion*, *id_combustible*)
- SUBVENCION_COMBUSTIBLE(id_subvencion, *id_combustible*, precio, fecha_inicio, fecha_fin)
- TIPO_VEHICULO(id_tipo_vehiculo, nombre, consumo_prom_diario) y VEHICULO(…, *id_tipo_vehiculo*)
- CARGA(id_carga, fecha_hora, *id_vehiculo*, *id_persona*, *id_surtidor*, *id_subvencion*, litros, estado)
- REGLA_DETECCION(id_regla, código, umbral, …) y ALERTA(id_alerta, *id_carga*, *id_regla*, estado)

Además, la propiedad de un vehículo cambia con el tiempo, así que «dueño» no es un atributo del vehículo:
es la relación PROPIEDAD_VEHICULO(id_propiedad, *id_vehiculo*, *id_persona*, fecha_inicio, fecha_fin).

Resultado: cada atributo no clave depende de la clave, de toda la clave y de nada más que la clave.

### Desnormalización controlada

| Objeto | Motivo | Cómo se mantiene coherente |
|---|---|---|
| `MV_CONSUMO_DIARIO_ESTACION` | Resúmenes por estación y día 15 veces más rápidos | Se refresca cada noche y a pedido (`pr_refrescar_resumen`) |
| `CARGA.id_subvencion` | Congela el precio vigente en el momento de la carga | Lo asigna el trigger de validación |
| `HISTORIAL.valor_anterior/valor_nuevo` | Texto libre de auditoría | Solo lo escriben los triggers |

## 4. Decisiones de diseño

- Claves primarias sustitutas (`IDENTITY`) y claves naturales como `UNIQUE` (CI + complemento, placa, RFID, chasis, nro de guía).
- Estados con `CHECK` (por ejemplo `carga.estado IN ('VALIDA','BLOQUEADA')`).
- Unicidad condicional con índices por función: una sola huella ACTIVA por dedo, un solo propietario vigente, un solo supervisor por estación, una sola solicitud PENDIENTE por alerta.
- Tablas en `TBS_TRAZIA_DATA` e índices en `TBS_TRAZIA_IDX`.

## 5. Correcciones aplicadas en la versión 3.0

| Hallazgo de la auditoría | Corrección |
|---|---|
| `historial` mezclaba fecha del evento y fecha de registro | Nueva columna `fecha_evento` (fecha de negocio); `fecha_hora` es la fecha de auditoría y la fija Oracle |
| `recepcion_combustible.placa_cisterna` obligatoria aunque un conteo no tiene cisterna | Ahora opcional y `ck_recepcion_cisterna`: obligatoria solo en RECEPCION, vacía en SALDO_INICIAL y CONTEO_FISICO |
| `funcionario.clave_hash` sin uso | Eliminada: el personal se autentica con su propia cuenta Oracle |
| FK polimórfica de `historial` sin documentar | Documentada aquí y en el diccionario, con prueba automática de huérfanos |
| Personas vs cuentas | `PERSONA` (1.067 filas) es toda persona registrada; solo 62 son `FUNCIONARIO` con cuenta Oracle, y las personas con `clave_portal` pueden entrar al portal |
