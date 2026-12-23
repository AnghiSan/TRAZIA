# TRAZIA - Índice de la documentación

| Dato | Valor |
|---|---|
| Proyecto | TRAZIA - Trazabilidad Inteligente de Abastecimientos |
| Versión de la documentación | 3.0 |
| Fecha | 21/12/2026 |

## Equipo y responsables

Ponga aquí los nombres reales (y los mismos en `.env`: `TRAZIA_INTEGRANTE_1` … `_4`).

| N° | Integrante | Área | Documentos a su cargo | KPI |
|---|---|---|---|---|
| 1 | (nombre) | Base de datos Oracle | modelos/, plsql/ | K01, K02, K03 |
| 2 | (nombre) | Infraestructura | guias/guia_nube.md, informes/informe_optimizacion.md | K04, K05, K06 |
| 3 | (nombre) | Aplicación y seguridad | seguridad/, guias/guia_github.md | K07, K08, K09 |
| 4 | (nombre) | Datos e inteligencia de negocio | analitica/, requerimientos/ | K10, K11, K12 |

## Documentos

| Carpeta | Documento | Cómo se hizo |
|---|---|---|
| `requerimientos/` | `especificacion_requerimientos.md`: problema, objetivos, actores, RF, RNF con umbrales, reglas RD, casos de uso, aceptación | Escrito |
| `modelos/` | `modelo_conceptual_logico_normalizacion.md`: E-R por dominio, modelo lógico, 1FN → 3FN | Escrito |
| `modelos/` | `modelo_fisico.md` y `diccionario_datos.md` | **Generados desde Oracle** (`deploy/generar_docs_bd.py`) |
| `seguridad/` | `matriz_controles.md`: controles con norma, riesgo, evidencia; auditoría; clasificación y retención | Escrito |
| `seguridad/` | `matriz_permisos.md` | **Generado desde Oracle** |
| `analitica/` | `fichas_kpi.md`: 12 fichas con fórmula, fuente, SQL de validación, decisión | Escrito + validado con `tests/validar_kpi.py` |
| `plsql/` | `catalogo_objetos.md` | **Generado desde Oracle** |
| `plsql/` | `catalogo_sql_demostracion.md`: 12 consultas con su resultado real | Ejecutado en Oracle |
| `informes/` | `informe_pruebas.md` (formato TST-xxx) e `informe_optimizacion.md` | Con los resultados de `evidence/` |
| `guias/` | `guia_nube.md` y `guia_github.md` | Pasos para el equipo (pendientes) |
| `manuales/` | `TRAZIA_Guia_de_usuario.docx`, `TRAZIA_Documentacion_tecnica.docx`, `TRAZIA_Documentacion_formal_v3.docx` | Word |

## Historial de cambios

| Versión | Fecha | Cambio |
|---|---|---|
| 1.0 | 10/12/2026 | Documentación de SICAC |
| 2.0 | 16/12/2026 | TRAZIA: guía de usuario y documentación técnica |
| 3.0 | 21/12/2026 | Documentos formales por carpeta según la auditoría crítica |

## Qué está hecho y qué no

Hecho, probado y con evidencia en `evidence/`: instalación limpia, pruebas de BD y web, validación de KPI,
respaldo, restauración, persistencia y retención de auditoría.

**No hecho** (le toca al equipo): despliegue en la nube con HTTPS, repositorio con los 4 integrantes y sus
commits, nombres reales de los responsables.
