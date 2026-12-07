-- STEP A1_reverse
BEGIN TRANSACTION;
UPDATE dbo.Ingredient WITH (ROWLOCK) SET stock = stock - 2 WHERE ingredient_id = 'C3TP';
GO
-- STEP A2_reverse
UPDATE dbo.Ingredient WITH (ROWLOCK) SET stock = stock - 1 WHERE ingredient_id = 'C3TQ';
GO
-- STEP A1_ordered
BEGIN TRANSACTION;
EXECUTE AS USER = 'web_manager';
BEGIN TRY
    EXEC teabar_api.usp_AdvanceOrder 'C3TMULTI', N'已完成';
    REVERT;
END TRY
BEGIN CATCH
    REVERT;
    THROW;
END CATCH;
GO
-- STEP A3
COMMIT TRANSACTION;
SELECT @@TRANCOUNT AS transaction_count;
