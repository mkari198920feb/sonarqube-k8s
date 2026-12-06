/*  00_precheck_source.sql
    Run against the ON-PREM SQL Server (read-only; safe in business hours).
    sqlcmd -S <onprem-host> -d master -v DbName="sonarqube" -i 00_precheck_source.sql -W -s"|"
    Every value printed here is copied into the runbook's pre-check table.
*/
SET NOCOUNT ON;
PRINT '=== 1. Server ===';
SELECT  SERVERPROPERTY('MachineName')     AS machine,
        SERVERPROPERTY('ProductVersion')  AS product_version,   -- MI restore needs source <= MI engine (always true for 2016-2022)
        SERVERPROPERTY('ProductLevel')    AS product_level,
        SERVERPROPERTY('Edition')         AS edition,
        SERVERPROPERTY('Collation')       AS server_collation;  -- MUST equal terraform var sql_mi.collation

PRINT '=== 2. Database ===';
SELECT  d.name,
        d.collation_name,                         -- MUST be *_CS_AS
        d.is_read_committed_snapshot_on,          -- MUST be 1 (SonarQube requirement)
        d.compatibility_level,
        d.recovery_model_desc,                    -- FULL required for the Log Replay Service (LRS) option
        d.state_desc,
        d.is_encrypted,                           -- 1 => TDE: export the certificate to MI before restore
        d.containment_desc
FROM sys.databases d
WHERE d.name = N'$(DbName)';

PRINT '=== 3. Size (MB) ===';
SELECT  type_desc,
        CAST(SUM(size) * 8.0 / 1024 AS decimal(18,1)) AS size_mb
FROM sys.master_files
WHERE database_id = DB_ID(N'$(DbName)')
GROUP BY type_desc;

PRINT '=== 4. Features not supported / needing action on MI General Purpose ===';
USE [$(DbName)];
SELECT 'memory_optimized_filegroups' AS feature, COUNT(*) AS cnt FROM sys.filegroups WHERE type = 'FX'
UNION ALL SELECT 'filestream_files', COUNT(*) FROM sys.database_files WHERE type_desc = 'FILESTREAM'
UNION ALL SELECT 'extra_data_files (>1 ROWS file is fine, listed for info)', COUNT(*) FROM sys.database_files WHERE type_desc = 'ROWS';

PRINT '=== 5. Principals (SQL users must be re-mapped to MI logins after restore) ===';
SELECT  dp.name, dp.type_desc, dp.default_schema_name, dp.authentication_type_desc,
        CONVERT(varchar(100), dp.sid, 1) AS sid_hex
FROM sys.database_principals dp
WHERE dp.type IN ('S','U','G','E','X') AND dp.principal_id > 4;

PRINT '=== 6. Schemas holding SonarQube tables (JDBC user default schema must match) ===';
SELECT s.name AS schema_name, COUNT(*) AS tables
FROM sys.tables t JOIN sys.schemas s ON s.schema_id = t.schema_id
GROUP BY s.name;

PRINT '=== 7. SonarQube schema migration level ===';
IF OBJECT_ID('dbo.schema_migrations') IS NOT NULL
    SELECT MAX(CAST(version AS bigint)) AS latest_schema_migration, COUNT(*) AS applied_migrations
    FROM dbo.schema_migrations;

PRINT '=== 8. Largest tables (drives restore + reindex time) ===';
SELECT TOP (15)
       s.name + '.' + t.name AS table_name,
       SUM(p.rows)           AS row_count,
       CAST(SUM(a.total_pages) * 8.0 / 1024 AS decimal(18,1)) AS total_mb
FROM sys.tables t
JOIN sys.schemas s          ON s.schema_id = t.schema_id
JOIN sys.indexes i          ON i.object_id = t.object_id
JOIN sys.partitions p       ON p.object_id = i.object_id AND p.index_id = i.index_id
JOIN sys.allocation_units a ON a.container_id = p.partition_id
WHERE i.index_id IN (0,1)
GROUP BY s.name, t.name
ORDER BY total_mb DESC;

PRINT '=== 9. Last full / log backups (LRS needs an unbroken log chain) ===';
SELECT TOP (10) b.type, b.backup_start_date, b.backup_finish_date, b.is_copy_only, b.has_backup_checksums,
       CAST(b.compressed_backup_size / 1048576.0 AS decimal(18,1)) AS compressed_mb
FROM msdb.dbo.backupset b
WHERE b.database_name = N'$(DbName)'
ORDER BY b.backup_finish_date DESC;
