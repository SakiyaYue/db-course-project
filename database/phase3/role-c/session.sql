IF DB_NAME() <> N'TeabarDB_Phase3_AB_Test'
   OR NOT EXISTS (SELECT 1 FROM sys.extended_properties
                  WHERE class = 0 AND name = N'TeabarDB.Phase3AB.Installed')
    THROW 52970, N'请连接已安装 A／B 的专用联测库。', 1;
IF @@TRANCOUNT <> 0
    THROW 52970, N'会话存在未结束的事务，请先检查并清理。', 1;
SET NOCOUNT ON;
SET ARITHABORT ON;
SET IMPLICIT_TRANSACTIONS OFF;
SET XACT_ABORT OFF;
SET LOCK_TIMEOUT 30000;
SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
SET DEADLOCK_PRIORITY NORMAL;
SELECT @@SPID AS session_id, DB_NAME() AS database_name,
       CONVERT(VARCHAR(32), SERVERPROPERTY('ProductVersion')) AS sql_server_version,
       d.is_read_committed_snapshot_on AS rcsi, s.transaction_isolation_level AS isolation_level,
       @@OPTIONS & 2 AS implicit_transactions
FROM sys.databases AS d
JOIN sys.dm_exec_sessions AS s ON s.session_id = @@SPID
WHERE d.database_id = DB_ID();
