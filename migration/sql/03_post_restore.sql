/*  03_post_restore.sql
    Run against SQL MANAGED INSTANCE after the restore has completed.
    Re-creates the SonarQube SQL login (password from Key Vault) and re-maps the restored database user,
    enforces SonarQube's database requirements, and refreshes statistics.

    SonarDbPassword=<from KV sonar-db-password> is read from the ENVIRONMENT (sqlcmd scripting variable), never argv.
    sqlcmd -S <mi-fqdn> -d master -G -b \
      -v DbName="sonarqube" SonarDbUser="sonarqube" \
         SourceDbUser="sonarqube" MiAdminLogin="sqlmiadmin" \
      -i 03_post_restore.sql

    SourceDbUser = the database user name that owns SonarQube's access on-prem (see 00_precheck, principals section). It is renamed
    to SonarDbUser if different, so the restored schema ownership is kept.
*/
SET NOCOUNT ON;

-- 1. Server login (MI master)
IF NOT EXISTS (SELECT 1 FROM sys.server_principals WHERE name = N'$(SonarDbUser)')
    CREATE LOGIN [$(SonarDbUser)] WITH PASSWORD = N'$(SonarDbPassword)', CHECK_POLICY = ON, CHECK_EXPIRATION = OFF,
                                        DEFAULT_DATABASE = [$(DbName)];
ELSE
    ALTER LOGIN [$(SonarDbUser)] WITH PASSWORD = N'$(SonarDbPassword)';
GO

USE [$(DbName)];
GO

-- 2. Re-map the restored (orphaned) database user to the MI login
IF N'$(SourceDbUser)' <> N'$(SonarDbUser)'
   AND EXISTS (SELECT 1 FROM sys.database_principals WHERE name = N'$(SourceDbUser)')
   AND NOT EXISTS (SELECT 1 FROM sys.database_principals WHERE name = N'$(SonarDbUser)')
    EXEC (N'ALTER USER [$(SourceDbUser)] WITH NAME = [$(SonarDbUser)]');

IF EXISTS (SELECT 1 FROM sys.database_principals WHERE name = N'$(SonarDbUser)')
    EXEC (N'ALTER USER [$(SonarDbUser)] WITH LOGIN = [$(SonarDbUser)]');
ELSE
    EXEC (N'CREATE USER [$(SonarDbUser)] FOR LOGIN [$(SonarDbUser)] WITH DEFAULT_SCHEMA = [dbo]');

-- SonarQube runs DDL during upgrades -> needs db_owner on its own database (same as on-prem requirement)
ALTER ROLE db_owner ADD MEMBER [$(SonarDbUser)];
GO

-- 3. SonarQube requirement: READ_COMMITTED_SNAPSHOT ON (prevents deadlocks under load)
IF (SELECT is_read_committed_snapshot_on FROM sys.databases WHERE name = N'$(DbName)') = 0
    ALTER DATABASE [$(DbName)] SET READ_COMMITTED_SNAPSHOT ON WITH ROLLBACK IMMEDIATE;
GO

-- 4. Database owner = MI admin (on-prem owner SID does not exist on MI)
ALTER AUTHORIZATION ON DATABASE::[$(DbName)] TO [$(MiAdminLogin)];
GO

-- 5. Fresh statistics after moving to new hardware
USE [$(DbName)];
EXEC sp_updatestats;
GO

-- 6. Report
SELECT d.name, d.collation_name, d.is_read_committed_snapshot_on, d.compatibility_level, d.state_desc,
       SUSER_SNAME(d.owner_sid) AS db_owner
FROM sys.databases d WHERE d.name = N'$(DbName)';

SELECT dp.name AS db_user, sp.name AS mapped_login, dp.default_schema_name
FROM sys.database_principals dp
LEFT JOIN sys.server_principals sp ON sp.sid = dp.sid
WHERE dp.name = N'$(SonarDbUser)';
