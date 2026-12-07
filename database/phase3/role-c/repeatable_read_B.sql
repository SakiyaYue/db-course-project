-- STEP B1
EXECUTE AS USER = 'web_manager';
BEGIN TRY
    DECLARE @lines teabar_api.RestockLines;
    INSERT @lines(ingredient_id, quantity) VALUES ('C3TP', 5);
    EXEC teabar_api.usp_ReceiveRestock 'C3TR', @lines;
    REVERT;
END TRY
BEGIN CATCH
    REVERT;
    THROW;
END CATCH;
SELECT @@TRANCOUNT AS transaction_count;
