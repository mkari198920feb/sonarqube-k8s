/*  06_lrs_backup_full.sql  (Option B, Log Replay Service)
    Run against the ON-PREM SQL Server. Starts the LRS chain: one full backup into a dedicated LRS folder.
    LRS requirements: FULL recovery model, CHECKSUM on every backup, all files for one database in one flat folder,
    unbroken log chain (pause any other LOG backup job, or point it at this same folder, for the migration window).

    NOTE: not COPY_ONLY on purpose: it becomes the base for the log chain LRS replays. It also becomes the
    on-prem differential base; tell the DBA team so their next differential is taken after this.

    sqlcmd -S <onprem-host> -d master -b -v DbName="sonarqube" LrsUrl="https://<acct>.blob.core.windows.net/sonarqube-migration/lrs/sonarqube" \
           ContainerUrl="https://<acct>.blob.core.windows.net/sonarqube-migration" SasToken="<sas>" Stamp="20261206T0100" -i 06_lrs_backup_full.sql
*/
SET NOCOUNT ON;

IF (SELECT recovery_model_desc FROM sys.databases WHERE name = N'$(DbName)') <> 'FULL'
BEGIN
    RAISERROR('Database is not in FULL recovery; LRS is not possible. Use Option A (offline backup/restore).', 16, 1);
    RETURN;
END

IF EXISTS (SELECT 1 FROM sys.credentials WHERE name = N'$(ContainerUrl)') DROP CREDENTIAL [$(ContainerUrl)];
CREATE CREDENTIAL [$(ContainerUrl)] WITH IDENTITY = 'SHARED ACCESS SIGNATURE', SECRET = '$(SasToken)';

BACKUP DATABASE [$(DbName)]
TO URL = N'$(LrsUrl)/$(DbName)_full_$(Stamp).bak'
WITH CHECKSUM, COMPRESSION, MAXTRANSFERSIZE = 4194304, BLOCKSIZE = 65536, STATS = 5;
-- Credential is kept: 07_lrs_backup_log.sql reuses it every 15 minutes until cutover. Dropped at cutover.
