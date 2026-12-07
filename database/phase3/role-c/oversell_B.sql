-- STEP B1
EXECUTE AS USER = 'web_manager';
BEGIN TRY
    EXEC teabar_api.usp_AdvanceOrder 'C3TSALE2', N'已完成';
    REVERT;
END TRY
BEGIN CATCH
    REVERT;
    THROW;
END CATCH;
