-- destructive development cleanup. run with psql as a PostgreSQL administrator.
-- example: psql -d postgres -v db_name=kompu -v db_role=kompu -f db/clean.sql

\set ON_ERROR_STOP on
\connect postgres

SELECT :'db_name' NOT IN ('postgres', 'template0', 'template1') AS safe_db \gset
\if :safe_db
\else
\echo 'Refusing to drop a PostgreSQL system database.'
\quit 3
\endif

SELECT :'db_role' <> 'postgres' AS safe_role \gset
\if :safe_role
\else
\echo 'Refusing to drop the postgres administrator role.'
\quit 3
\endif

SELECT pg_terminate_backend(pid) FROM pg_stat_activity
WHERE datname = :'db_name' AND pid <> pg_backend_pid();

DROP DATABASE IF EXISTS :"db_name" WITH (FORCE);
DROP ROLE IF EXISTS :"db_role";
