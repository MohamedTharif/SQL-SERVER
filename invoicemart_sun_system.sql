-- Corrected combined report script
SET NOCOUNT ON;

DECLARE @top_header NVARCHAR(MAX);
DECLARE @whole_body NVARCHAR(MAX) = N'';        -- initialize
DECLARE @whole_HTML NVARCHAR(MAX);

--------------------------------------------------------------------------------
-- Section 1: Backup status (pivot last 7 days)
--------------------------------------------------------------------------------
DECLARE @cols NVARCHAR(MAX) = N'';
DECLARE @query NVARCHAR(MAX);
DECLARE @html1 NVARCHAR(MAX);

-- Build list of last 7 dates as column headers (YYYY-MM-DD) and as pivot list
WITH _Dates AS (
    SELECT CAST(DATEADD(DAY, -v.number, CAST(GETDATE() AS DATE)) AS DATE) AS theDate
    FROM master.dbo.spt_values v
    WHERE v.type='P' AND v.number BETWEEN 0 AND 6
)
SELECT @cols = STRING_AGG(QUOTENAME(CONVERT(VARCHAR(10), theDate, 23)), ',')
                WITHIN GROUP (ORDER BY theDate DESC)
FROM _Dates;

SET @query = N'
;WITH Calendar AS
(
    SELECT CAST(DATEADD(DAY, -v.number, CAST(GETDATE() AS DATE)) AS DATE) AS theDate
    FROM master.dbo.spt_values v
    WHERE v.type=''P'' AND v.number BETWEEN 0 AND 6
)
, BackupData AS
(
    SELECT  
          B.DBNmae AS database_name,
          CASE B.backupType
              WHEN ''Database'' THEN ''Full''
              WHEN ''DIFF'' THEN ''Differential''
              WHEN ''Log'' THEN ''Transaction Log''
              ELSE B.backupType
          END AS backup_type,
          CAST(B.BackupEndTime AS DATE) AS backup_date,
          ''Succeeded'' AS status
    FROM [DBADB].[dbo].[BackupInfoData] B
    WHERE B.BackupEndTime >= (SELECT MIN(theDate) FROM Calendar)
      AND B.DBNmae IN ('''','''') --change 1
      AND B.backupType IS NOT NULL
)
, WithNotRun AS
(
    SELECT DISTINCT 
           d.DBNmae AS database_name,
           bt.backup_type,
           cal.theDate AS backup_date,
           ISNULL(bd.status, ''Not Run'') AS status
    FROM (VALUES (''Full''),(''Differential''),(''Transaction Log'')) bt(backup_type)
    CROSS JOIN Calendar cal
    CROSS JOIN (
        SELECT DISTINCT DBNmae 
        FROM [DBADB].[dbo].[BackupInfoData]
        WHERE DBNmae IN ('''','''') --change 2
          AND backupType IS NOT NULL
    ) d
    LEFT JOIN BackupData bd
        ON bd.database_name = d.DBNmae
        AND bd.backup_type = bt.backup_type
        AND bd.backup_date = cal.theDate
)
SELECT backup_type, database_name, ' + @cols + '
FROM
(
    SELECT backup_type, database_name, backup_date, status
    FROM WithNotRun
) src
PIVOT
(
    MAX(status) FOR backup_date IN (' + @cols + ')
) p
ORDER BY database_name, backup_type;';

-- Execute and store result in temp table
IF OBJECT_ID('tempdb..#Results') IS NOT NULL DROP TABLE #Results;
CREATE TABLE #Results (
    backup_type NVARCHAR(50),
    database_name NVARCHAR(255),
    d1 NVARCHAR(50),
    d2 NVARCHAR(50),
    d3 NVARCHAR(50),
    d4 NVARCHAR(50),
    d5 NVARCHAR(50),
    d6 NVARCHAR(50),
    d7 NVARCHAR(50)
);

INSERT INTO #Results
EXEC sp_executesql @query;

-- Build header (ordered dates)
DECLARE @header NVARCHAR(MAX);
SELECT @header =
    N'<tr><th>Backup Type</th><th>Database Name</th>' +
    STRING_AGG('<th>' + CONVERT(VARCHAR(10), theDate, 23) + '</th>', '')
        WITHIN GROUP (ORDER BY theDate DESC)
    + '</tr>'
FROM (
    SELECT CAST(DATEADD(DAY, -v.number, CAST(GETDATE() AS DATE)) AS DATE) AS theDate
    FROM master.dbo.spt_values v
    WHERE v.type='P' AND v.number BETWEEN 0 AND 6
) d;


DECLARE @body NVARCHAR(MAX) = N'';
SELECT @body = COALESCE(
    STRING_AGG(
        '<tr><td>' + ISNULL(backup_type,'') + '</td><td>' + ISNULL(database_name,'') + '</td>' +
        '<td>' + ISNULL(d1,'') + '</td>' +
        '<td>' + ISNULL(d2,'') + '</td>' +
        '<td>' + ISNULL(d3,'') + '</td>' +
        '<td>' + ISNULL(d4,'') + '</td>' +
        '<td>' + ISNULL(d5,'') + '</td>' +
        '<td>' + ISNULL(d6,'') + '</td>' +
        '<td>' + ISNULL(d7,'') + '</td></tr>'
    , '')WITHIN GROUP (ORDER BY database_name, backup_type)
    , N'')
FROM #Results


-- Final HTML for backup section
SET @html1 = 
N'<div><h3>Backup Status Report (Last 7 Days)</h3>
  <style>
        table {border-collapse:collapse; width:100%; margin-bottom:20px;}
        th {background-color:#1E90FF; color:white; padding:6px; border:1px solid black; text-align:center;}
        td {padding:6px; border:1px solid black; color:black; text-align:center;}
    </style>
<table>' + @header + @body + '</table></div>';

-- Append safely to whole_body
SET @whole_body = COALESCE(@whole_body, N'') + @html1;

--------------------------------------------------------------------------------
-- Section 2: Job (Index) report (pivot last 7 days)
--------------------------------------------------------------------------------
-- Job names list
IF OBJECT_ID('tempdb..#JobNames') IS NOT NULL DROP TABLE #JobNames;
CREATE TABLE #JobNames (JobName sysname);
INSERT INTO #JobNames (JobName)
VALUES ('DBA Index Rebuild'); -- change 3

DECLARE @col NVARCHAR(MAX) = N'';
DECLARE @sql NVARCHAR(MAX);

-- Build list of last 7 days for pivot columns
WITH _Cal AS (
    SELECT CAST(DATEADD(DAY, -v.number, CAST(GETDATE() AS DATE)) AS DATE) AS RunDate
    FROM master.dbo.spt_values v
    WHERE v.type = 'P' AND v.number BETWEEN 0 AND 6
)
SELECT @col = STRING_AGG(QUOTENAME(CONVERT(VARCHAR(10), RunDate, 23)), ',')
              WITHIN GROUP (ORDER BY RunDate DESC)
FROM (SELECT DISTINCT RunDate FROM _Cal) d;

SET @sql = N'
;WITH Calendar AS
(
    SELECT CAST(DATEADD(DAY, -v.number, CAST(GETDATE() AS DATE)) AS DATE) AS RunDate
    FROM master.dbo.spt_values v
    WHERE v.type = ''P'' AND v.number BETWEEN 0 AND 6
),
JobRuns AS
(
    SELECT 
        j.name AS JobName,
        CAST(msdb.dbo.agent_datetime(h.run_date, h.run_time) AS DATE) AS RunDate,
        CASE h.run_status 
            WHEN 1 THEN ''Succeeded''
            WHEN 0 THEN ''Failed''
            ELSE ''Other''
        END AS Status,
        CASE 
            WHEN h.message LIKE ''%Command executed successfully for ALL%'' 
                 OR h.message LIKE ''%Command executed successfully for database: ALL%'' 
            THEN ''All User Databases''
            WHEN h.message LIKE ''%Command executed successfully for database:%'' 
            THEN LTRIM(RTRIM(SUBSTRING(h.message, CHARINDEX(''database:'', h.message) + LEN(''database:''), 200)))
            WHEN h.message LIKE ''%ALTER INDEX%ON [%]%'' 
            THEN SUBSTRING(h.message, CHARINDEX(''['', h.message) + 1, 
                           CHARINDEX('']'', h.message) - CHARINDEX(''['', h.message) - 1)
            ELSE NULL
        END AS DatabaseName
    FROM msdb.dbo.sysjobhistory h
    INNER JOIN msdb.dbo.sysjobs j ON h.job_id = j.job_id
    WHERE j.name IN (SELECT JobName FROM #JobNames)
      AND h.step_id > 0
      AND msdb.dbo.agent_datetime(h.run_date, h.run_time) >= DATEADD(DAY, -7, GETDATE())
      AND (h.message LIKE ''%database:%'' OR h.message LIKE ''%ALTER INDEX%'' OR h.message LIKE ''%ALL%'')
),
JobSchedules AS
(
    SELECT 
        j.name AS JobName,
        STRING_AGG(
            CASE 
                WHEN ss.freq_type = 4 THEN ''Occurs every day at '' +
                     FORMAT(ss.active_start_time/10000, ''00'') + '':'' + 
                     FORMAT((ss.active_start_time/100)%100, ''00'')
                WHEN ss.freq_type = 8 THEN ''Occurs every week on '' +
                     DATENAME(WEEKDAY, DATEADD(DAY, ss.freq_interval-1, 0)) +
                     '' at '' + FORMAT(ss.active_start_time/10000, ''00'') + '':'' + 
                                 FORMAT((ss.active_start_time/100)%100, ''00'')
                ELSE ''Other Schedule''
            END, ''; ''
        ) AS ScheduleDescription
    FROM msdb.dbo.sysjobs j
    INNER JOIN msdb.dbo.sysjobschedules s ON j.job_id = s.job_id
    INNER JOIN msdb.dbo.sysschedules ss ON s.schedule_id = ss.schedule_id
    WHERE j.name IN (SELECT JobName FROM #JobNames)
    GROUP BY j.name
),
JobData AS
(
    SELECT 
        CASE 
            WHEN j.JobName LIKE ''%reorg%'' THEN ''Index Reorg''
            WHEN j.JobName LIKE ''%rebuild%'' THEN ''Index Rebuild''
            WHEN j.JobName LIKE ''%Indexoptimize%'' OR j.JobName LIKE ''%IndexOptimize%'' THEN ''Index ReOrg/ReBuild''
            ELSE j.JobName 
        END AS ActivityType,
        ISNULL(r.DatabaseName, ''ALL'') AS DatabaseName,
        c.RunDate,
        ISNULL(r.Status, ''Not Run'') AS Status,
        ISNULL(sch.ScheduleDescription, '''') AS ScheduleDescription
    FROM (SELECT DISTINCT JobName FROM #JobNames) j
    CROSS JOIN Calendar c
    LEFT JOIN JobRuns r 
        ON j.JobName = r.JobName AND c.RunDate = r.RunDate
    LEFT JOIN JobSchedules sch 
        ON j.JobName = sch.JobName
)
SELECT ActivityType, DatabaseName, ScheduleDescription, ' + @col + '
FROM
(
    SELECT ActivityType, DatabaseName, ScheduleDescription, RunDate, Status
    FROM JobData
) src
PIVOT
(
    MAX(Status) FOR RunDate IN (' + @col + ')
) p
ORDER BY DatabaseName, ActivityType;
';

-- Store pivot results
IF OBJECT_ID('tempdb..#JobReport') IS NOT NULL DROP TABLE #JobReport;
CREATE TABLE #JobReport (
    ActivityType NVARCHAR(200),
    DatabaseName NVARCHAR(200),
    ScheduleDescription NVARCHAR(MAX),
    d1 NVARCHAR(50),
    d2 NVARCHAR(50),
    d3 NVARCHAR(50),
    d4 NVARCHAR(50),
    d5 NVARCHAR(50),
    d6 NVARCHAR(50),
    d7 NVARCHAR(50)
);

INSERT INTO #JobReport
EXEC sp_executesql @sql;

-- Build HTML for Job report
DECLARE @header2 NVARCHAR(MAX);
DECLARE @body2 NVARCHAR(MAX) = N'';
DECLARE @HTML2 NVARCHAR(MAX);

SELECT @header2 =
    N'<tr><th>Activity Type</th><th>Database Name</th><th>Index Maintenance Details</th>' +
    STRING_AGG('<th>' + CONVERT(VARCHAR(10), RunDate, 23) + '</th>', '')
        WITHIN GROUP (ORDER BY RunDate DESC)
    + '</tr>'
FROM (
    SELECT CAST(DATEADD(DAY, -v.number, CAST(GETDATE() AS DATE)) AS DATE) AS RunDate
    FROM master.dbo.spt_values v
    WHERE v.type = 'P' AND v.number BETWEEN 0 AND 6
) d;

-- Use STRING_AGG to assemble rows in stable order
SELECT @body2 = COALESCE(
    STRING_AGG(
        '<tr><td>' + ISNULL(ActivityType,'') + '</td>' +
        '<td>' + ISNULL(DatabaseName,'') + '</td>' +
        '<td>' + ISNULL(ScheduleDescription,'') + '</td>' +
        '<td>' + ISNULL(d1,'') + '</td>' +
        '<td>' + ISNULL(d2,'') + '</td>' +
        '<td>' + ISNULL(d3,'') + '</td>' +
        '<td>' + ISNULL(d4,'') + '</td>' +
        '<td>' + ISNULL(d5,'') + '</td>' +
        '<td>' + ISNULL(d6,'') + '</td>' +
        '<td>' + ISNULL(d7,'') + '</td></tr>'
    , '') WITHIN GROUP (ORDER BY DatabaseName, ActivityType)
    , N'')
FROM #JobReport

SET @HTML2 = 
N'<div>
    <h3>Index Maintenance Details</h3>
    <style>
        table {border-collapse:collapse; width:100%; margin-bottom:20px;}
        th {background-color:#1E90FF; color:white; padding:6px; border:1px solid black; text-align:center;}
        td {padding:6px; border:1px solid black; color:black; text-align:center;}
    </style>
    <table>' + @header2 + N'<tbody>' + @body2 + N'</tbody></table>
</div>';


-- Append safely
SET @whole_body = COALESCE(@whole_body, N'') + @HTML2;

--------------------------------------------------------------------------------
-- Section 3: DBCC DBINFO integrity info
--------------------------------------------------------------------------------
IF OBJECT_ID('tempdb..#DBCCInfo') IS NOT NULL DROP TABLE #DBCCInfo;
IF OBJECT_ID('tempdb..#DBIntegrityStatus') IS NOT NULL DROP TABLE #DBIntegrityStatus;

CREATE TABLE #DBCCInfo (
    ParentObject NVARCHAR(255),
    [Object] NVARCHAR(255),
    Field NVARCHAR(255),
    Value NVARCHAR(255)
);

CREATE TABLE #DBIntegrityStatus (
    DatabaseName SYSNAME,
    IntegrityCheckStatus NVARCHAR(400)
);

DECLARE @DBName SYSNAME;
DECLARE @rSQL NVARCHAR(MAX);

DECLARE db_cursor CURSOR FOR
SELECT name 
FROM sys.databases
WHERE name IN ('','')   -- change 4
  AND state_desc = 'ONLINE';

OPEN db_cursor;
FETCH NEXT FROM db_cursor INTO @DBName;

WHILE @@FETCH_STATUS = 0
BEGIN
    TRUNCATE TABLE #DBCCInfo;

    -- Run DBCC DBINFO and capture results
    SET @rSQL = N'INSERT INTO #DBCCInfo EXEC (''DBCC DBINFO(' + QUOTENAME(@DBName) + ') WITH TABLERESULTS'')';
    BEGIN TRY
        EXEC (@rSQL);
    END TRY
    BEGIN CATCH
        -- If DBCC DBINFO not allowed or other error, record as not performed
        INSERT INTO #DBIntegrityStatus (DatabaseName, IntegrityCheckStatus)
        VALUES (@DBName, 'DBCC DBINFO failed or not permitted');
        FETCH NEXT FROM db_cursor INTO @DBName;
        CONTINUE;
    END CATCH;

    -- Insert status (if last known good row exists)
    INSERT INTO #DBIntegrityStatus (DatabaseName, IntegrityCheckStatus)
    SELECT 
        @DBName,
    CASE 
        WHEN Field = 'dbi_dbccLastKnownGood' 
             AND TRY_CONVERT(DATETIME, Value) = '1900-01-01'
        THEN 'Not performed (Recommend to perform integrity check)'
        
        WHEN Field = 'dbi_dbccLastKnownGood' 
             AND TRY_CONVERT(DATETIME, Value) > DATEADD(MONTH, -3, GETDATE())
        THEN 'Last integrity check was done on "' +
             CONVERT(VARCHAR(30), TRY_CONVERT(DATETIME, Value), 120) 
             + '" (server local time)'
             
        WHEN Field = 'dbi_dbccLastKnownGood' 
             AND TRY_CONVERT(DATETIME, Value) <= DATEADD(MONTH, -3, GETDATE())
        THEN 'Integrity check is older than 3 months (last run on "' +
             CONVERT(VARCHAR(30), TRY_CONVERT(DATETIME, Value), 120) 
             + '") – Recommend to perform integrity check'
             
        ELSE 'Not performed (Recommend to perform integrity check)'
    END
FROM #DBCCInfo
WHERE Field = 'dbi_dbccLastKnownGood';

    -- If the query above didn't insert anything (no matching Field), insert default
    IF NOT EXISTS (SELECT 1 FROM #DBIntegrityStatus WHERE DatabaseName = @DBName)
    BEGIN
        INSERT INTO #DBIntegrityStatus (DatabaseName, IntegrityCheckStatus)
        VALUES (@DBName, 'Not performed (Recommend to perform integrity check)');
    END

    FETCH NEXT FROM db_cursor INTO @DBName;
END

CLOSE db_cursor;
DEALLOCATE db_cursor;

-- Build HTML for integrity statuses
DECLARE @HTML3 NVARCHAR(MAX) = N'';
SELECT @HTML3 = 
N'<div><h3>Database Integrity Check Status</h3>
  <style>
        table {border-collapse:collapse; width:100%; margin-bottom:20px;}
        th {background-color:#1E90FF; color:white; padding:6px; border:1px solid black; text-align:center;}
        td {padding:6px; border:1px solid black; color:black; text-align:center;}
    </style>
<table>
<tr><th>Database Name</th><th>Integrity Check Status</th></tr>' +
COALESCE((
    SELECT STRING_AGG('<tr><td>' + DatabaseName + '</td><td>' + IntegrityCheckStatus + '</td></tr>', '')
    FROM #DBIntegrityStatus
), N'') +
'</table></div>';

SET @whole_body = COALESCE(@whole_body, N'') + @HTML3;

DECLARE @subject NVARCHAR(200);

SET @subject = 'Weekly Maintenance Report - ' + CAST(@@SERVERNAME AS NVARCHAR(128));

--------------------------------------------------------------------------------
-- Send Email (Database Mail)
--------------------------------------------------------------------------------
-- Ensure @whole_body is not NULL
IF @whole_body IS NULL SET @whole_body = N'<div><i>No report data found</i></div>';

EXEC msdb.dbo.sp_send_dbmail
    @profile_name = '',   -- Change
    @recipients = '',  -- Change
    @subject = @subject,
    @body = @whole_body,
    @body_format = 'HTML';

--------------------------------------------------------------------------------
-- Cleanup
--------------------------------------------------------------------------------
DROP TABLE IF EXISTS #Results;
DROP TABLE IF EXISTS #JobReport;
DROP TABLE IF EXISTS #JobNames;
DROP TABLE IF EXISTS #DBCCInfo;
DROP TABLE IF EXISTS #DBIntegrityStatus;

SET NOCOUNT OFF;

--------------------------------------------------------------------------------
-- Backupinfo
--------------------------------------------------------------------------------
--INSERT INTO DBADB.dbo.Backupinfodata

--SELECT
--    CONVERT(CHAR(100), SERVERPROPERTY('Servername')) AS ServerName,
--    bs.database_name,
--    bs.backup_start_date,
--    bs.backup_finish_date,
--    bs.expiration_date,
--    CASE bs.type
--        WHEN 'D' THEN 'Database'
--        WHEN 'I' THEN 'DIFF'
--        WHEN 'L' THEN 'Log'
--    END AS BackupType,
--    bs.backup_size,
--    bmf.physical_device_name,
--    bs.name AS BackupSetName,
--    bs.description
--FROM msdb.dbo.backupset bs
--INNER JOIN msdb.dbo.backupmediafamily bmf 
--    ON bmf.media_set_id = bs.media_set_id
--WHERE bs.backup_start_date >= DATEADD(DAY, -8, GETDATE())
--  AND NOT EXISTS (
--      SELECT 1
--      FROM DBADB.dbo.Backupinfodata t
--      WHERE t.DbNmae   = bs.database_name
--        AND t.BackupStartDate = bs.backup_start_date
--        AND t.BackupEndTime= bs.backup_finish_date
--        AND t.BackupType      = CASE bs.type
--                                  WHEN 'D' THEN 'Database'
--                                  WHEN 'I' THEN 'DIFF'
--                                  WHEN 'L' THEN 'Log'
--                                END
--  )
--ORDER BY bs.database_name, bs.backup_finish_date;
--------------------------------------------------------------------------------
-- Backupinfo table
--------------------------------------------------------------------------------
--USE [DBADB]
--GO


--SET ANSI_NULLS ON
--GO

--SET QUOTED_IDENTIFIER ON
--GO

--CREATE TABLE [dbo].[BackupInfoData](
--	[Servername] [varchar](50) NULL,
--	[DBNmae] [varchar](70) NULL,
--	[BackupStartDate] [datetime] NULL,
--	[BackupEndTime] [datetime] NULL,
--	[ExpDate] [datetime] NULL,
--	[backupType] [varchar](50) NULL,
--	[BackupSize] [bigint] NULL,
--	[PhysicalDeviceName] [varchar](max) NULL,
--	[backupName] [varchar](255) NULL,
--	[description] [varchar](255) NULL
--) ON [PRIMARY] TEXTIMAGE_ON [PRIMARY]
--GO




