# TRAZIA - Relevamiento y especificación de requerimientos

| Dato | Valor |
|---|---|
| Proyecto | TRAZIA - Trazabilidad Inteligente de Abastecimientos |
| Documento | Especificación de requerimientos (relevamiento, RF, RNF, reglas, casos de uso, aceptación) |
| Versión | 3.0 |
| Fecha | 21/12/2026 |
| Responsables | Integrante 1 (BD), Integrante 2 (infraestructura), Integrante 3 (aplicación y seguridad), Integrante 4 (datos y BI). Ponga los nombres reales en `docs/README.md` |
| Estado | Aprobado por el equipo para la entrega final |

## Historial de cambios

| Versión | Fecha | Cambio |
|---|---|---|
| 1.0 | 03/12/2026 | Primera versión (SICAC): tablas, roles y reglas del documento del curso |
| 2.0 | 16/12/2026 | Proyecto renombrado TRAZIA; portal del usuario; 12 KPI |
| 3.0 | 21/12/2026 | Documento formal según la auditoría crítica: RNF con umbrales, criterios de aceptación por RF, casos de uso |

## Contenido

1. Problema y justificación
2. Objetivos
3. Alcance y restricciones
4. Actores
5. Requerimientos funcionales (RF)
6. Requerimientos no funcionales (RNF)
7. Reglas de negocio (RD-01 a RD-09)
8. Casos de uso y escenarios
9. Criterios de aceptación y trazabilidad a las pruebas

## 1. Problema y justificación

El combustible subvencionado en Bolivia tiene un precio menor al de los países vecinos. Eso favorece el
desvío: cargas repetidas del mismo vehículo, cargas en varias estaciones el mismo día, compras en bidones
para revender y faltantes en los tanques de las estaciones. Hoy el control se hace con planillas y no se
cruzan los datos de la persona, el vehículo, la estación y el inventario.

TRAZIA registra cada carga con la identidad verificada de quien carga, evalúa reglas de detección en el
mismo momento y **bloquea** la carga sospechosa y al vehículo (o a la persona, si carga en bidones) hasta
que un supervisor lo revise. Así la detección deja de ser posterior y pasa a ser preventiva.

**Datos:** todos los datos del proyecto son **ficticios** (personas, CI, placas, correos `@correo.test` y
`@trazia.test`). TRAZIA **no** está integrado con la ANH, YPFB, el RUAT ni el SEGIP; esas integraciones
quedan fuera del alcance académico.

## 2. Objetivos

**General:** construir un sistema sobre Oracle Database que registre, controle y audite las cargas de
combustible, con detección automática de anomalías y bloqueo inmediato.

**Específicos:**

1. Modelar en Oracle las 18 tablas del dominio en 3FN, con integridad referencial y reglas CHECK.
2. Implementar el motor de reglas RD-01 a RD-09 en PL/SQL (triggers y paquetes).
3. Aplicar mínimo privilegio con 5 roles Oracle y una cuenta técnica para el portal.
4. Auditar accesos, cambios críticos y lecturas de datos personales con Unified Auditing.
5. Ofrecer una web para el personal y un portal para la persona (historial y pedido de desbloqueo).
6. Medir la operación con 12 KPI validados contra las tablas base.
7. Entregar instalación reproducible con Docker, respaldo, restauración y evidencias de prueba.

## 3. Alcance y restricciones

| Incluido | Excluido |
|---|---|
| Registro de cargas a vehículos y en bidones | Integración real con ANH, YPFB, RUAT, SEGIP |
| Motor de reglas con bloqueo automático | Lector biométrico real (la huella es **simulada**) |
| Portal de la persona: historial y solicitud de desbloqueo | Pagos y facturación electrónica |
| Inventario: saldo inicial, recepciones de cisterna, conteo físico | App móvil |
| Monitoreo de Oracle, respaldo y restauración | Alta disponibilidad (Data Guard, RAC) |

**Restricciones:** Oracle Database 23ai Free (límite de 2 CPU, 2 GB de RAM y 12 GB de datos de usuario);
ejecución en Docker; claves solo en `.env`; el puerto 1521 nunca se publica a Internet.

**Huella simulada:** el campo "Código de huella simulado" recibe un texto (`HUELLA-<CI>` en la demostración)
que se compara con el hash guardado en `huella_digital`. Un sistema real necesita un lector biométrico con
su SDK, que entregue una plantilla cifrada, y una comparación por similitud, no por igualdad de texto.

## 4. Actores

| Actor | Rol Oracle | Qué hace |
|---|---|---|
| Empleado de surtidor | ROL_EMPLEADO | Registra cargas en su estación (solo con huella) |
| Encargado de estación | ROL_ESTACION | Registra personas, vehículos, propiedad y recepciones de su estación |
| Supervisor (uno por estación) | ROL_SUPERVISOR | Revisa alertas, aprueba o rechaza desbloqueos, ajusta reglas |
| Auditoría | ROL_AUDITORIA | Lee historial, auditoría de Oracle y datos enmascarados; no modifica nada |
| Administrador de BD | ROL_DBA_TRAZIA | Personal, catálogos, monitoreo, respaldo |
| Persona (conductor o comprador) | cuenta técnica TRAZIA_PORTAL | Ve su historial y pide desbloqueo |
| Proceso nocturno | job TRAZIA_PROCESO_NOCTURNO | RD-09 por lotes y refresco de la vista materializada |

## 5. Requerimientos funcionales

| ID | Requerimiento | Actor | Prioridad |
|---|---|---|---|
| RF-01 | Iniciar sesión con usuario, correo o celular; cada funcionario usa su propia cuenta Oracle | Personal | Alta |
| RF-02 | Registrar una carga a vehículo verificando la huella de quien carga | Empleado | Alta |
| RF-03 | Registrar una carga en bidones (máximo por persona y por día) | Empleado | Alta |
| RF-04 | Evaluar RD-01 a RD-08 en cada carga y bloquear carga y vehículo o persona si hay alerta | Sistema | Alta |
| RF-05 | Evaluar RD-09 por lotes cada noche | Sistema | Media |
| RF-06 | Revisar alertas (ATENDIDA o DESCARTADA) con observación obligatoria | Supervisor | Alta |
| RF-07 | Resolver solicitudes de desbloqueo (aprobar desbloquea; rechazar mantiene el bloqueo) | Supervisor | Alta |
| RF-08 | Registrar personas, huellas, vehículos y propiedad | Estación | Alta |
| RF-09 | Registrar saldo inicial, recepciones de cisterna y conteo físico | Estación | Media |
| RF-10 | Portal: crear o recuperar cuenta con CI + fecha de nacimiento + celular | Persona | Alta |
| RF-11 | Portal: ver solo su historial de cargas y pedir desbloqueo de sus alertas | Persona | Alta |
| RF-12 | Ver historial de cambios con fecha del evento y fecha de auditoría | Supervisor, Auditoría | Media |
| RF-13 | Tablero con 12 KPI y su decisión asociada | Supervisor, Auditoría, DBA | Media |
| RF-14 | Reportes y exportación CSV segura | Supervisor, Auditoría | Media |
| RF-15 | Monitoreo de CPU, RAM, volumen, E/S, sesiones y SQL | DBA | Media |
| RF-16 | Administrar personal (alta, baja, clave) y reglas | DBA, Supervisor | Media |
| RF-17 | Respaldo y restauración verificada | DBA | Alta |

## 6. Requerimientos no funcionales

| ID | Categoría | Requerimiento | Umbral medible | Cómo se verifica |
|---|---|---|---|---|
| RNF-01 | Rendimiento | La consulta de cargas del día usa índice | < 1 ms promedio con 66.000 cargas | test_bd sección 7 (0,191 ms) |
| RNF-02 | Rendimiento | Resúmenes por estación usan la vista materializada | al menos 5 veces más rápido que el cálculo directo | test_bd sección 7 (8,38 → 0,55 ms) |
| RNF-03 | Rendimiento | Registro de una carga con todas las reglas | < 2 s en la web | prueba manual y test_bd sección 3 |
| RNF-04 | Seguridad | Mínimo privilegio | 5 roles exactos; ningún rol operativo escribe directo en CARGA | test_bd sección 2 |
| RNF-05 | Seguridad | Claves del portal | PBKDF2-SHA256, 600.000 iteraciones, sal de 16 bytes | test_web (hash `P3$pbkdf2_sha256$600000$`) |
| RNF-06 | Seguridad | Fuerza bruta | 10 intentos fallidos → 429 por 15 min | test_web, al final |
| RNF-07 | Seguridad | No revelar si un usuario existe | mismo mensaje y mismo trabajo de cálculo | test_web |
| RNF-08 | Auditoría | Toda sesión, DML crítico y lectura de datos personales queda auditada | 6 políticas activas | test_bd sección 5 |
| RNF-09 | Disponibilidad | Los datos sobreviven a recrear los contenedores | 0 filas perdidas | evidence/persistencia.txt |
| RNF-10 | Recuperación | Restauración comprobada | 0 objetos inválidos y conteos iguales por tabla | evidence/restauracion.txt |
| RNF-11 | Instalación | Reproducible y sin pasos manuales | 1 comando; falla con error ante cualquier problema | evidence/instalacion.log |
| RNF-12 | Usabilidad | Interfaz en español, pantallas por rol | 0 errores 500 en las pantallas de cada rol | test_web |
| RNF-13 | Privacidad | Auditoría ve el CI enmascarado | `****` en vw_persona_enmascarada | test_bd sección 2 |

## 7. Reglas de negocio

| Código | Regla | Umbral (tabla REGLA_DETECCION) | Efecto |
|---|---|---|---|
| RD-01 | Volumen diario por vehículo | > 100 % del máximo diario de su tipo (+5 %) en 24 h | Carga BLOQUEADA, vehículo BLOQUEADO |
| RD-01-PROP | Volumen diario por propietario | > 120 L en 24 h sumando sus vehículos | Igual |
| RD-02 | Múltiples estaciones | > 2 estaciones en 24 h | Igual |
| RD-03 | Frecuencia de cargas | > 3 cargas en 24 h | Igual |
| RD-04 | Porcentaje de tanque acumulado | > 150 % del tanque en 24 h | Igual |
| RD-05 | Desplazamiento imposible | > 120 km/h entre dos cargas | Igual |
| RD-06 | Carga mayor al tanque | una carga > 100 % del tanque (+5 %) | Igual |
| RD-07 | Volumen en bidones por persona | > 60 L en 24 h | Carga BLOQUEADA, persona BLOQUEADA |
| RD-08 | Frecuencia de bidones | > 2 despachos en 24 h | Igual |
| RD-09 | Consumo sostenido | > 150 % del esperado en 30 días (por lotes) | Alerta para revisión |

Reglas adicionales: una carga sin huella válida no se registra (ORA-20016); un vehículo o persona
bloqueados no cargan (ORA-20010); el empleado solo registra en su estación; una recepción de cisterna
exige placa y un saldo inicial o conteo físico no la llevan (`ck_recepcion_cisterna`).

## 8. Casos de uso y escenarios

```mermaid
flowchart LR
    E([Empleado]) --> UC1[Registrar carga con huella]
    E --> UC2[Registrar carga en bidones]
    ES([Encargado de estación]) --> UC3[Registrar persona, huella y vehículo]
    ES --> UC4[Registrar recepción o conteo]
    S([Supervisor]) --> UC5[Revisar alerta]
    S --> UC6[Resolver solicitud de desbloqueo]
    S --> UC7[Ver KPI y reportes]
    A([Auditoría]) --> UC8[Consultar historial y auditoría]
    A --> UC7
    D([DBA]) --> UC9[Administrar personal y catálogos]
    D --> UC10[Monitorear, respaldar y restaurar]
    P([Persona]) --> UC11[Ver mi historial]
    P --> UC12[Pedir desbloqueo]
    UC1 -.incluye.-> M[[Motor de reglas: bloquea]]
    UC2 -.incluye.-> M
    UC12 -.extiende.-> UC6
```

**Escenario 1 (UC1, normal):** el empleado elige surtidor, escribe placa, CI y código de huella simulado y
los litros. La huella coincide, ninguna regla se dispara: la carga queda VÁLIDA.

**Escenario 2 (UC1 con alerta):** el mismo vehículo carga 4 veces en 24 h. La cuarta carga queda BLOQUEADA
por RD-03, el vehículo pasa a BLOQUEADO y la siguiente carga se rechaza.

**Escenario 3 (UC12 → UC6):** la persona entra al portal con su CI, ve la carga bloqueada y escribe el
motivo. El supervisor de esa estación aprueba: la alerta pasa a ATENDIDA y el vehículo vuelve a ACTIVO.
Un supervisor de otra estación no puede tocarla (ORA-20003).

**Escenario 4 (UC2):** una persona compra 40 L y luego 30 L en bidones el mismo día. La segunda compra
queda BLOQUEADA por RD-07 y la persona queda BLOQUEADA.

## 9. Criterios de aceptación y trazabilidad

| RF | Criterio de aceptación | Prueba | Resultado (21/12/2026) |
|---|---|---|---|
| RF-01 | Entra con usuario, correo y celular; clave mala muestra mensaje genérico | test_web «Pantalla de acceso» | OK |
| RF-02 | Huella equivocada rechazada; huella correcta registra | test_bd sección 3 | OK |
| RF-03 | Bidones 40 + 30 L: segunda BLOQUEADA | test_bd sección 3 | OK |
| RF-04 | Cada alerta deja la carga BLOQUEADA y bloquea vehículo o persona | test_bd sección 3, validación de datos | OK |
| RF-05 | El job existe y RD-09 genera alertas | instalacion.log (45 alertas RD-09) | OK |
| RF-06 | Supervisor de otra estación no revisa | test_bd sección 3 | OK |
| RF-07 | Aprobar desbloquea el vehículo | test_bd sección 3 | OK |
| RF-08 | Estación registra; empleado no escribe directo | test_bd sección 2 | OK |
| RF-09 | Recepción sin placa rechazada; conteo sin placa aceptado | test_bd sección 1b | OK |
| RF-10 | Datos que no coinciden: mensaje genérico | test_bd y test_web | OK |
| RF-11 | La persona ve solo lo suyo; el portal no lee tablas | test_bd sección 2 | OK |
| RF-12 | Historial con Fecha Evento y Fecha Auditoría | test_web y test_bd 1b | OK |
| RF-13 | 12 vistas con datos y validadas contra tablas base | test_bd sección 4, evidence/validacion_kpi.txt | OK |
| RF-14 | CSV descarga como text/csv con fórmulas escapadas | test_web | OK |
| RF-15 | DBA ve monitoreo; supervisor no | test_bd sección 6, test_web | OK |
| RF-16 | Clave débil rechazada al crear personal | test_bd sección 2 | OK |
| RF-17 | Restauración con conteos iguales | evidence/restauracion.txt | OK |

El detalle de cada prueba (ID, pasos, resultado esperado y obtenido) está en
`docs/informes/informe_pruebas.md`.
