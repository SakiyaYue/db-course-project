-- STEP B1_reverse
SET DEADLOCK_PRIORITY LOW;
BEGIN TRANSACTION;
UPDATE dbo.Ingredient WITH (ROWLOCK) SET stock = stock + 5 WHERE ingredient_id = 'C3TQ';
GO
-- STEP B2_reverse
UPDATE dbo.Ingredient WITH (ROWLOCK) SET stock = stock + 5 WHERE ingredient_id = 'C3TP';
GO
-- STEP B1_ordered
EXECUTE AS USER = 'web_manager';
BEGIN TRY
    DECLARE @lines teabar_api.RestockLines;
    INSERT @lines(ingredient_id, quantity) VALUES ('C3TP', 5), ('C3TQ', 5);
    EXEC teabar_api.usp_ReceiveRestock 'C3TR', @lines;
    REVERT;
END TRY
BEGIN CATCH
    REVERT;
    THROW;
END CATCH;
SELECT @@TRANCOUNT AS transaction_count;
