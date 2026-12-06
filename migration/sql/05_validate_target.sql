/*  05_validate_target.sql
    Gate check on SQL MI before SonarQube app nodes are started. Fails (non-zero exit with -b) on any violation.

    sqlcmd -S <mi-fqdn> -d master -G -b -v DbName="sonarqube" SonarDbUser="sonarqube" ExpectedCollation="SQL_Latin1_General_CP1_CS_AS" -i 05_validate_target.sql
*/
SET NOCOUNT ON;

DECLARE @errors int = 0;

DECLARE @srvColl sysname = CAST(SERVERPROPERTY('Collation') AS sysname);
IF @srvColl <> N'$(ExpectedCollation)'
BEGIN RAISERROR('FAIL: MI server collation %s <> expected $(ExpectedCollation)', 10, 1, @srvColl) WITH NOWAIT; SET @errors += 1; END

IF NOT EXISTS (SELECT 1 FROM sys.databases WHERE name = N'$(DbName)' AND state_desc = 'ONLINE')
BEGIN RAISERROR('FAIL: database $(DbName) is not ONLINE', 10, 1) WITH NOWAIT; SET @errors += 1; END

IF EXISTS (SELECT 1 FROM sys.databases WHERE name = N'$(DbName)' AND collation_name NOT LIKE N'%[_]CS[_]AS%')
BEGIN RAISERROR('FAIL: database collation is not CS_AS', 10, 1) WITH NOWAIT; SET @errors += 1; END

IF EXISTS (SELECT 1 FROM sys.databases WHERE name = N'$(DbName)' AND is_read_committed_snapshot_on = 0)
BEGIN RAISERROR('FAIL: READ_COMMITTED_SNAPSHOT is OFF', 10, 1) WITH NOWAIT; SET @errors += 1; END

IF NOT EXISTS (SELECT 1 FROM sys.server_principals WHERE name = N'$(SonarDbUser)' AND is_disabled = 0)
BEGIN RAISERROR('FAIL: login $(SonarDbUser) missing or disabled', 10, 1) WITH NOWAIT; SET @errors += 1; END

DECLARE @mapped int;
DECLARE @chk nvarchar(max) = N'SELECT @m = COUNT(*) FROM [$(DbName)].sys.database_principals dp
  JOIN sys.server_principals sp ON sp.sid = dp.sid WHERE dp.name = N''$(SonarDbUser)''';
EXEC sp_executesql @chk, N'@m int OUTPUT', @m = @mapped OUTPUT;
IF @mapped = 0
BEGIN RAISERROR('FAIL: database user $(SonarDbUser) is orphaned (not mapped to login)', 10, 1) WITH NOWAIT; SET @errors += 1; END

IF @errors > 0
    RAISERROR('Validation FAILED with %d error(s). Do NOT start SonarQube.', 16, 1, @errors);
ELSE
    PRINT 'Validation PASSED: collation, state, RCSI, login and user mapping are correct.';
