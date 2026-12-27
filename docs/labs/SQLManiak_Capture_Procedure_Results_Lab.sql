-- SQLManiak: capture stored procedure results
-- Run in a new EMPTY LAB database, in one SSMS/sqlcmd connection.
-- Execute batches in order. Never run in production.
-- Expected error 8164 is caught in the nested INSERT EXEC example.
-- Expected results are based on documentation, not a live execution.

-- Example 1
CREATE SCHEMA CaptureLab;
GO

CREATE TABLE CaptureLab.Customer
(
    CustomerId int NOT NULL PRIMARY KEY,
    CustomerName nvarchar(100) NOT NULL,
    IsActive bit NOT NULL
);

INSERT INTO CaptureLab.Customer (CustomerId, CustomerName, IsActive)
VALUES (1, N'Ada', 1), (2, N'Max', 0), (3, N'Iga', 1);

CREATE TABLE CaptureLab.CustomerSnapshot
(
    CustomerId int NOT NULL,
    CustomerName nvarchar(100) NOT NULL,
    CapturedAtUtc datetime2(7) NOT NULL
);
GO

-- Example 2
CREATE PROCEDURE CaptureLab.SaveActiveCustomers
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @CapturedAtUtc datetime2(7) = SYSUTCDATETIME();

    INSERT INTO CaptureLab.CustomerSnapshot
        (CustomerId, CustomerName, CapturedAtUtc)
    SELECT CustomerId, CustomerName, @CapturedAtUtc
    FROM CaptureLab.Customer
    WHERE IsActive = 1;
END;
GO
EXEC CaptureLab.SaveActiveCustomers;

SELECT CustomerId, CustomerName, CapturedAtUtc
FROM CaptureLab.CustomerSnapshot
ORDER BY CustomerId;
GO

-- Example 3
CREATE PROCEDURE CaptureLab.GetCustomers
    @IsActive bit
AS
BEGIN
    SET NOCOUNT ON;
    PRINT N'Reading customers';

    SELECT CustomerId, CustomerName
    FROM CaptureLab.Customer
    WHERE IsActive = @IsActive;
END;
GO

CREATE TABLE #Captured
(
    CustomerId int NOT NULL,
    CustomerName nvarchar(100) NOT NULL
);

INSERT INTO #Captured (CustomerId, CustomerName)
EXEC CaptureLab.GetCustomers @IsActive = 1;

SELECT CustomerId, CustomerName
FROM #Captured ORDER BY CustomerId;
GO

-- Example 4
EXEC sys.sp_describe_first_result_set
    @tsql = N'EXEC CaptureLab.GetCustomers @IsActive = @p;',
    @params = N'@p bit';

SELECT column_ordinal, name, system_type_name, is_nullable,
       error_number, error_message
FROM sys.dm_exec_describe_first_result_set_for_object
    (OBJECT_ID(N'CaptureLab.GetCustomers'), 0)
ORDER BY column_ordinal;
GO

-- Example 5
CREATE PROCEDURE CaptureLab.GetTwoSets
AS
BEGIN
    SET NOCOUNT ON;
    SELECT 10 AS CustomerId, CAST(N'First' AS nvarchar(100)) AS CustomerName;
    SELECT 20 AS AnotherId, CAST(N'Second' AS nvarchar(100)) AS AnotherName;
END;
GO

CREATE TABLE #TwoSets
(
    Id int NOT NULL,
    Name nvarchar(100) NOT NULL
);

INSERT INTO #TwoSets (Id, Name)
EXEC CaptureLab.GetTwoSets;

SELECT Id, Name FROM #TwoSets ORDER BY Id;
GO

-- Example 6
CREATE PROCEDURE CaptureLab.GetViaCapture
AS
BEGIN
    SET NOCOUNT ON;
    CREATE TABLE #InnerCapture
    (
        CustomerId int NOT NULL,
        CustomerName nvarchar(100) NOT NULL
    );

    INSERT INTO #InnerCapture (CustomerId, CustomerName)
    EXEC CaptureLab.GetCustomers @IsActive = 1;

    SELECT CustomerId, CustomerName FROM #InnerCapture;
END;
GO

CREATE TABLE #OuterCapture
(
    CustomerId int NOT NULL,
    CustomerName nvarchar(100) NOT NULL
);

BEGIN TRY
    INSERT INTO #OuterCapture (CustomerId, CustomerName)
    EXEC CaptureLab.GetViaCapture;
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,
           ERROR_MESSAGE() AS ErrorMessage,
           XACT_STATE() AS TransactionState;
END CATCH;
GO

-- Example 7
DECLARE @Customers TABLE
(
    CustomerId int NOT NULL PRIMARY KEY,
    CustomerName nvarchar(100) NOT NULL
);

INSERT INTO @Customers (CustomerId, CustomerName)
SELECT CustomerId, CustomerName
FROM CaptureLab.Customer
WHERE IsActive = 1;

SELECT CustomerId, CustomerName
FROM @Customers ORDER BY CustomerId;
GO

SELECT CustomerId, CustomerName
INTO #ActiveSnapshot
FROM CaptureLab.Customer
WHERE IsActive = 1;

SELECT CustomerId, CustomerName
FROM #ActiveSnapshot ORDER BY CustomerId;
GO

-- Example 8
CREATE TABLE #DynamicCapture
(
    CustomerId int NOT NULL,
    CustomerName nvarchar(100) NOT NULL
);

DECLARE @Statement nvarchar(max) =
    N'SELECT CustomerId, CustomerName
      FROM CaptureLab.Customer
      WHERE IsActive = @active;';

INSERT INTO #DynamicCapture (CustomerId, CustomerName)
EXEC sys.sp_executesql @Statement, N'@active bit', @active = 1;

SELECT CustomerId, CustomerName
FROM #DynamicCapture ORDER BY CustomerId;
GO

-- Example 9
CREATE FUNCTION CaptureLab.ActiveCustomers(@IsActive bit)
RETURNS TABLE
AS
RETURN
(
    SELECT CustomerId, CustomerName
    FROM CaptureLab.Customer
    WHERE IsActive = @IsActive
);
GO

SELECT CustomerId, CustomerName
FROM CaptureLab.ActiveCustomers(1)
WHERE CustomerId > 1;

INSERT INTO CaptureLab.CustomerSnapshot
    (CustomerId, CustomerName, CapturedAtUtc)
SELECT CustomerId, CustomerName, SYSUTCDATETIME()
FROM CaptureLab.ActiveCustomers(1);
GO

-- Example 10
CREATE TABLE #ChangedCustomers
(
    CustomerId int NOT NULL,
    OldIsActive bit NOT NULL,
    NewIsActive bit NOT NULL
);

UPDATE CaptureLab.Customer
SET IsActive = 0
OUTPUT INSERTED.CustomerId, DELETED.IsActive, INSERTED.IsActive
INTO #ChangedCustomers (CustomerId, OldIsActive, NewIsActive)
WHERE CustomerId = 3 AND IsActive = 1;

SELECT CustomerId, OldIsActive, NewIsActive FROM #ChangedCustomers;
GO
