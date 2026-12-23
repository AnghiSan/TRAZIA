-- Ejemplo de config.sql. NO lo edite aqui: deploy/instalar_bd.sh genera config.sql
-- (en la carpeta raiz, ignorado por git) con los valores de su archivo .env.
-- Las claves deben cumplir la politica de Oracle: 9+ caracteres, 2 mayusculas,
-- 2 minusculas, 2 numeros y 2 simbolos (use # o _ ; no use & ni comillas).
DEFINE DB_CONN          = "localhost:1521/FREEPDB1"
DEFINE SYSTEM_PWD       = "cambie_esto"
DEFINE OWNER_PWD        = "cambie_esto"
DEFINE PORTAL_PWD       = "cambie_esto"
DEFINE DEMO_PWD         = "cambie_esto"
DEFINE PORTAL_DEMO_PWD  = "cambie_esto"
