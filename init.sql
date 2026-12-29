-- Create separate logical databases to maintain clean microservice boundaries
-- while keeping Docker deployment lightweight on a single PostgreSQL instance.
SELECT 'CREATE DATABASE auction_db OWNER auction'
WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'auction_db')\gexec

SELECT 'CREATE DATABASE audit_db OWNER auction'
WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'audit_db')\gexec
