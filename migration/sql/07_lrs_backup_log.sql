/*  07_lrs_backup_log.sql  (Option B: run every 15 min from a SQL Agent job until cutover)
    At cutover, run it one last time AFTER SonarQube on-prem is stopped (tail-of-log), note the file name,
    and pass it to lrs-complete.sh as --last-backup-name.

    sqlcmd -S <onprem-host> -d master -b -v DbName="sonarqube" LrsUrl="https://<acct>.blob.core.windows.net/sonarqube-migration/lrs/sonarqube" -i 07_lrs_backup_log.sql
*/
SET NOCOUNT ON;
DECLARE @stamp varchar(20) = FORMAT(SYSUTCDATETIME(), 'yyyyMMddTHHmmss');
DECLARE @file  nvarchar(512) = N'$(LrsUrl)/$(DbName)_log_' + @stamp + N'.trn';

BACKUP LOG [$(DbName)] TO URL = @file
WITH CHECKSUM, COMPRESSION, MAXTRANSFERSIZE = 4194304, BLOCKSIZE = 65536;

SELECT @file AS log_backup_url, REVERSE(LEFT(REVERSE(@file), CHARINDEX('/', REVERSE(@file)) - 1)) AS last_backup_name;
