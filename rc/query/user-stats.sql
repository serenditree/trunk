ANALYZE;
SELECT schemaname,
       relname                                       AS table_name,
       n_live_tup                                    AS est_rows,
       n_dead_tup                                    AS dead_rows,
       PG_SIZE_PRETTY(PG_TOTAL_RELATION_SIZE(relid)) AS total_size,
       last_autovacuum,
       last_autoanalyze
FROM pg_stat_user_tables
ORDER BY n_live_tup DESC;
