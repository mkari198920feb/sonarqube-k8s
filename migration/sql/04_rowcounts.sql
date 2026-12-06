/*  04_rowcounts.sql
    Exact row counts for every SonarQube table. Run against source (after the freeze) and target (after restore);
    rowcount-compare.sh diffs the two outputs. Uses COUNT_BIG(*), not the catalog estimates.

    sqlcmd -S <server> -d sonarqube -h -1 -W -s"|" -i 04_rowcounts.sql -o counts_<side>.txt
*/
SET NOCOUNT ON;

DECLARE @sql nvarchar(max) = N'';

SELECT @sql = @sql + N'SELECT ''' + s.name + N'.' + t.name + N''' AS tbl, COUNT_BIG(*) AS cnt FROM '
            + QUOTENAME(s.name) + N'.' + QUOTENAME(t.name) + N' WITH (NOLOCK) UNION ALL '
FROM sys.tables t
JOIN sys.schemas s ON s.schema_id = t.schema_id
WHERE t.is_ms_shipped = 0;

SET @sql = LEFT(@sql, LEN(@sql) - LEN(N' UNION ALL')) + N' ORDER BY tbl;';

EXEC sp_executesql @sql;
