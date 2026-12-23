# TRAZIA - Guía de despliegue en la nube (trabajo del equipo)

| Dato | Valor |
|---|---|
| Documento | Despliegue de TRAZIA en una VM en la nube, con HTTPS |
| Versión | 3.0 |
| Fecha | 21/12/2026 |
| Responsable | Integrante 2 (Infraestructura) |
| Estado | **Pendiente: no realizado.** Necesita una cuenta en la nube y un dominio del equipo |

## Historial de cambios

| Versión | Fecha | Cambio |
|---|---|---|
| 2.0 | 16/12/2026 | Pasos resumidos en el README |
| 3.0 | 21/12/2026 | Guía paso a paso y lista de evidencias (hallazgo F-03) |

## Contenido

1. Requisitos
2. Pasos
3. Reglas de seguridad
4. Lista de evidencias

## 1. Requisitos

- VM Linux (Ubuntu 22.04 o 24.04) con **al menos 2 vCPU, 4 GB de RAM y 30 GB de disco** (Oracle Free usa hasta 2 GB de RAM).
  Sirven Oracle Cloud, AWS, Azure o GCP (con crédito de estudiante). Se probó solo en x86_64; si elige una VM ARM, compruebe antes que la imagen de Oracle arranque.
- Un nombre de dominio o subdominio que apunte a la IP pública de la VM (registro A). Sin dominio no hay certificado HTTPS.

## 2. Pasos

En la VM, un comando por línea:

```
sudo apt update && sudo apt install -y docker.io docker-compose-v2 git
sudo usermod -aG docker $USER
exit
```

Vuelva a entrar por SSH y:

```
git clone https://github.com/USUARIO/trazia.git
cd trazia
bash deploy/instalar_bd.sh
nano .env
```

En `.env` agregue o cambie: `TRAZIA_DOMINIO=trazia.sudominio.com` y `TRAZIA_HTTPS=1`. Luego:

```
docker compose --profile https up -d --build
docker compose ps
```

Abra `https://trazia.sudominio.com`. El certificado lo pide Caddy a Let's Encrypt automáticamente.

## 3. Reglas de seguridad

- En el firewall de la nube (Security Group / Security List) abra **solo 22 (SSH, de preferencia solo desde su IP), 80 y 443**.
- **Nunca abra el 1521.** Oracle solo escucha en 127.0.0.1 dentro de la VM. Para administrar, use un túnel: `ssh -L 1521:localhost:1521 usuario@IP`.
- Use claves SSH, no contraseña.
- Programe el respaldo diario: `crontab -e` y la línea `0 2 * * * cd /home/USUARIO/trazia && bash deploy/backup.sh >> backups/cron.log 2>&1`.
- Copie los respaldos fuera de la VM (almacenamiento cifrado). No los suba a GitHub.

## 4. Lista de evidencias

- [ ] Captura de la VM creada (proveedor, tamaño, región).
- [ ] Captura del firewall con solo 22, 80 y 443.
- [ ] Captura del navegador con el candado HTTPS en la pantalla de acceso.
- [ ] `docker compose ps` con `trazia-oracle` (healthy), `trazia-app` y `caddy`.
- [ ] Prueba desde fuera de que el 1521 está cerrado: `nc -vz IP 1521` debe fallar.
- [ ] En la VM: `python3 -m venv v && v/bin/pip install oracledb && v/bin/python tests/test_web.py https://trazia.sudominio.com` con resultado OK.
- [ ] Un respaldo hecho en la nube (`ls backups/`).
