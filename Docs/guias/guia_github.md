# TRAZIA - Guía para el repositorio de GitHub (trabajo del equipo)

| Dato | Valor |
|---|---|
| Documento | Cómo publicar TRAZIA en GitHub con los 4 integrantes |
| Versión | 3.0 |
| Fecha | 21/12/2026 |
| Responsable | Todo el equipo |
| Estado | **Pendiente**: lo hace el equipo con sus propias cuentas |

## Historial de cambios

| Versión | Fecha | Cambio |
|---|---|---|
| 3.0 | 21/12/2026 | Primera versión, según la auditoría (hallazgos F-01, F-02 y F-04) |

## Contenido

1. Regla principal: una sola raíz
2. Crear el repositorio y subir el proyecto
3. Los 4 integrantes: ramas y pull requests
4. Lista de evidencias que pide el docente

## 1. Regla principal: una sola raíz

El repositorio debe tener **exactamente** esta estructura, sin carpetas numeradas por encima:

```
README.md  CHANGELOG.md  CONTRIBUTING.md  docker-compose.yml  .env.example  .gitignore
app/  data/  database/  deploy/  docs/  evidence/  tests/
```

Los scripts usan rutas como `database/01_seguridad.sql` y `app/templates/`: si el proyecto queda dentro de
carpetas como `01_codigo_madre/`, la instalación no encuentra los archivos y se detiene con
«ERROR: faltan archivos».

**Nunca suba**: `.env` (claves), `backups/` y `*.dmp` (datos), `app/venv/`, `__pycache__/`. El `.gitignore`
del proyecto ya los excluye.

## 2. Crear el repositorio y subir el proyecto

Si ya subieron las 12 carpetas numeradas, lo más simple es **crear un repositorio nuevo** (por ejemplo
`trazia`) y borrar el anterior desde *Settings → Danger Zone* cuando el nuevo esté bien.

En la VM, dentro de la carpeta `trazia` que sale del zip:

```
git init -b main
git add .
git status
git commit -m "TRAZIA v3.0"
git remote add origin https://github.com/USUARIO/trazia.git
git push -u origin main
```

En `git status` revise que **no** aparezcan `.env`, `backups/` ni archivos `.dmp`.

Desde la web (sin terminal): *Add file → Upload files* y arrastre **el contenido** de la carpeta `trazia`
(no la carpeta misma). Los archivos que empiezan con punto (`.gitignore`, `.env.example`) se ven en el Finder
con `Cmd + Shift + .`.

## 3. Los 4 integrantes: ramas y pull requests

1. El dueño invita a los otros 3: *Settings → Collaborators → Add people*.
2. Cada integrante trabaja en su rama, sobre sus archivos:

| Integrante | Rama sugerida | Archivos |
|---|---|---|
| 1 · Base de datos | `bd/ajustes` | `database/`, `data/`, `docs/modelos/` |
| 2 · Infraestructura | `infra/nube` | `deploy/`, `docker-compose.yml`, `docs/guias/guia_nube.md` |
| 3 · Aplicación y seguridad | `app/seguridad` | `app/`, `docs/seguridad/` |
| 4 · Datos y BI | `bi/kpi` | `database/05_analitica.sql`, `app/indicadores.py`, `docs/analitica/` |

```
git checkout -b bd/ajustes
git add database/02_tablas.sql
git commit -m "Ajusta comentario de historial"
git push -u origin bd/ajustes
```

3. En GitHub: *Compare & pull request*. Otro integrante revisa y aprueba; luego *Merge*.
4. Cada cambio importante se anota en `CHANGELOG.md`.
5. Cada uno pone su nombre real en su `.env` (`TRAZIA_INTEGRANTE_1` … `_4`) para que aparezca en los KPI.

## 4. Lista de evidencias

- [ ] Captura de *Insights → Contributors* con los 4 integrantes y sus commits.
- [ ] Al menos un pull request revisado por cada integrante.
- [ ] Captura de la raíz del repositorio (estructura de la sección 1).
- [ ] Captura de que `.env` no está en el repositorio.
- [ ] `CHANGELOG.md` con la versión 3.0.
