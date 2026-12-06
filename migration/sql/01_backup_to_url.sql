/*  01_backup_to_url.sql
    Run against the ON-PREM SQL Server. Writes a COPY_ONLY, CHECKSUM, compressed full backup straight to
    the Azure migration container (no local disk, does not break the existing backup chain).

    sqlcmd -S <onprem-host> -d master -b \
      -v DbName="sonarqube" ContainerUrl="https://<acct>.blob.core.windows.net/sonarqube-migration" \
         SasToken="<user-delegation SAS without leading ?>" BackupName="sonarqube_full_20261206T0100" \
      -i 01_backup_to_url.sql

    4 stripes keeps each blob well under the 200 GB block-blob limit and parallelises the upload.
*/
SET NOCOUNT ON;

IF EXISTS (SELECT 1 FROM sys.credentials WHERE name = N'$(ContainerUrl)')
    DROP CREDENTIAL [$(ContainerUrl)];

CREATE CREDENTIAL [$(ContainerUrl)]
    WITH IDENTITY = 'SHARED ACCESS SIGNATURE',
         SECRET   = '$(SasToken)';

PRINT 'Starting backup of $(DbName) at ' + CONVERT(varchar(30), SYSUTCDATETIME(), 126) + 'Z';

BACKUP DATABASE [$(DbName)]
TO  URL = N'$(ContainerUrl)/$(DbName)/$(BackupName)_1of4.bak',
    URL = N'$(ContainerUrl)/$(DbName)/$(BackupName)_2of4.bak',
    URL = N'$(ContainerUrl)/$(DbName)/$(BackupName)_3of4.bak',
    URL = N'$(ContainerUrl)/$(DbName)/$(BackupName)_4of4.bak'
WITH COPY_ONLY,
     CHECKSUM,
     COMPRESSION,
     MAXTRANSFERSIZE = 4194304,
     BLOCKSIZE       = 65536,
     STATS           = 5;

-- Verify the backup is readable end-to-end before anyone touches MI
RESTORE VERIFYONLY
FROM URL = N'$(ContainerUrl)/$(DbName)/$(BackupName)_1of4.bak',
     URL = N'$(ContainerUrl)/$(DbName)/$(BackupName)_2of4.bak',
     URL = N'$(ContainerUrl)/$(DbName)/$(BackupName)_3of4.bak',
     URL = N'$(ContainerUrl)/$(DbName)/$(BackupName)_4of4.bak'
WITH CHECKSUM;

PRINT 'Backup + verify completed at ' + CONVERT(varchar(30), SYSUTCDATETIME(), 126) + 'Z';

-- Remove the SAS from the source server as soon as it is no longer needed
DROP CREDENTIAL [$(ContainerUrl)];
