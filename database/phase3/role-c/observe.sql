-- 手工运行时填两个窗口的 @@SPID。自动运行器绑定前两个问号。
DECLARE @session_a INT = ?, @session_b INT = ?;
SELECT r.session_id, r.blocking_session_id, r.wait_type, r.wait_resource, r.wait_time
FROM sys.dm_exec_requests AS r
WHERE r.session_id IN (@session_a, @session_b)
ORDER BY r.session_id;

SELECT l.request_session_id, l.resource_type, l.request_mode, l.request_status,
       RTRIM(l.resource_description) AS resource_description, l.resource_associated_entity_id,
       OBJECT_NAME(CASE WHEN l.resource_type = 'OBJECT'
                        THEN TRY_CONVERT(INT, l.resource_associated_entity_id)
                        ELSE p.object_id END, DB_ID()) AS object_name,
       idx.name AS index_name
FROM sys.dm_tran_locks AS l
LEFT JOIN sys.partitions AS p
    ON l.resource_type IN ('KEY', 'PAGE', 'RID', 'HOBT') AND p.hobt_id = l.resource_associated_entity_id
LEFT JOIN sys.indexes AS idx ON idx.object_id = p.object_id AND idx.index_id = p.index_id
WHERE l.resource_database_id = DB_ID()
  AND l.request_session_id IN (@session_a, @session_b)
ORDER BY l.request_session_id, l.resource_type, l.request_status, l.resource_associated_entity_id;
