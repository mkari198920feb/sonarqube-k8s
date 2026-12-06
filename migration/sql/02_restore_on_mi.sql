/*  02_restore_on_mi.sql
    Run against SQL MANAGED INSTANCE (master) as the Entra DBA admin or sqlmiadmin.
    Uses the MI system-assigned identity (granted Storage Blob Data Reader by Terraform), so no SAS on MI.

    sqlcmd -S <mi-fqdn> -d master -G -b \
      -v DbName="sonarqube" ContainerUrl="https://<acct>.blob.core.windows.net/sonarqube-migration" \
         BackupName="sonarqube_full_20261206T0100" \
      -i 02_restore_on_mi.sql

    Notes
    - MI restores are asynchronous: the statement returns once the restore is accepted, then completes in the
      background. restore-mi.sh polls sys.dm_operation_status until it finishes.
    - WITH MOVE / REPLACE / NORECOVERY are not supported for RESTORE FROM URL on MI. To re-run a rehearsal,
      DROP the database first (restore-mi.sh does this behind an explicit --replace flag).
*/
SET NOCOUNT ON;

IF NOT EXISTS (SELECT 1 FROM sys.credentials WHERE name = N'$(ContainerUrl)')
    CREATE CREDENTIAL [$(ContainerUrl)] WITH IDENTITY = 'Managed Identity';

IF DB_ID(N'$(DbName)') IS NOT NULL
BEGIN
    RAISERROR('Database $(DbName) already exists on MI. Drop it explicitly (restore-mi.sh --replace) before restoring.', 16, 1);
    RETURN;
END

PRINT 'Submitting restore of $(DbName) at ' + CONVERT(varchar(30), SYSUTCDATETIME(), 126) + 'Z';

RESTORE DATABASE [$(DbName)]
FROM URL = N'$(ContainerUrl)/$(DbName)/$(BackupName)_1of4.bak',
     URL = N'$(ContainerUrl)/$(DbName)/$(BackupName)_2of4.bak',
     URL = N'$(ContainerUrl)/$(DbName)/$(BackupName)_3of4.bak',
     URL = N'$(ContainerUrl)/$(DbName)/$(BackupName)_4of4.bak';
