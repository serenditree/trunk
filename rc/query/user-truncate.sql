SELECT 'TRUNCATE ' || STRING_AGG(FORMAT('%I.%I', schemaname, relname), ', ')
FROM pg_stat_user_tables
\gexec
