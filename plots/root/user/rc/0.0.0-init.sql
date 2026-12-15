-- ---------------------------------------------------------------------------------------------------------------------
-- LOCAL ONLY (same roles as the remote cluster)
-- ---------------------------------------------------------------------------------------------------------------------
CREATE ROLE "serenditree" WITH LOGIN PASSWORD 'serenditree';
ALTER DATABASE "serenditree" OWNER TO "serenditree";
