-- Large Dataset Generation Script for MSSQL
-- Generates substantial amounts of test data for migration simulation

-- Create additional tables for more complex data
CREATE TABLE audit_logs (
    log_id BIGINT IDENTITY(1,1) PRIMARY KEY,
    user_id INT,
    action_type NVARCHAR(50),
    table_name NVARCHAR(50),
    record_id INT,
    old_values NVARCHAR(MAX),
    new_values NVARCHAR(MAX),
    timestamp DATETIMEOFFSET DEFAULT SYSDATETIMEOFFSET(),
    ip_address NVARCHAR(45),
    user_agent NVARCHAR(MAX)
);

CREATE TABLE product_reviews (
    review_id BIGINT IDENTITY(1,1) PRIMARY KEY,
    product_id INT FOREIGN KEY REFERENCES products(product_id),
    user_id INT FOREIGN KEY REFERENCES users(user_id),
    rating INT CHECK (rating >= 1 AND rating <= 5),
    title NVARCHAR(200),
    review_text NVARCHAR(MAX),
    helpful_votes INT DEFAULT 0,
    created_at DATETIMEOFFSET DEFAULT SYSDATETIMEOFFSET(),
    updated_at DATETIMEOFFSET DEFAULT SYSDATETIMEOFFSET()
);

CREATE TABLE inventory_movements (
    movement_id BIGINT IDENTITY(1,1) PRIMARY KEY,
    product_id INT FOREIGN KEY REFERENCES products(product_id),
    movement_type NVARCHAR(20) CHECK (movement_type IN ('IN', 'OUT', 'ADJUSTMENT')),
    quantity INT NOT NULL,
    cost_per_unit DECIMAL(10,4),
    reference_type NVARCHAR(50), -- 'PURCHASE', 'SALE', 'ADJUSTMENT', etc.
    reference_id INT,
    notes NVARCHAR(MAX),
    created_at DATETIMEOFFSET DEFAULT SYSDATETIMEOFFSET()
);

CREATE TABLE user_sessions (
    session_id UNIQUEIDENTIFIER DEFAULT NEWID() PRIMARY KEY,
    user_id INT FOREIGN KEY REFERENCES users(user_id),
    session_token NVARCHAR(255) NOT NULL,
    ip_address NVARCHAR(45),
    user_agent NVARCHAR(MAX),
    created_at DATETIMEOFFSET DEFAULT SYSDATETIMEOFFSET(),
    last_activity DATETIMEOFFSET DEFAULT SYSDATETIMEOFFSET(),
    expires_at DATETIMEOFFSET,
    is_active BIT DEFAULT 1
);

CREATE TABLE product_images (
    image_id BIGINT IDENTITY(1,1) PRIMARY KEY,
    product_id INT FOREIGN KEY REFERENCES products(product_id),
    image_url NVARCHAR(500),
    alt_text NVARCHAR(200),
    display_order INT DEFAULT 0,
    image_data VARBINARY(MAX), -- This will help increase data size
    created_at DATETIMEOFFSET DEFAULT SYSDATETIMEOFFSET()
);

-- Create indexes for better performance during data generation
CREATE INDEX IX_audit_logs_user_id ON audit_logs(user_id);
CREATE INDEX IX_audit_logs_timestamp ON audit_logs(timestamp);
CREATE INDEX IX_product_reviews_product_id ON product_reviews(product_id);
CREATE INDEX IX_product_reviews_user_id ON product_reviews(user_id);
CREATE INDEX IX_inventory_movements_product_id ON inventory_movements(product_id);
CREATE INDEX IX_user_sessions_user_id ON user_sessions(user_id);
CREATE INDEX IX_product_images_product_id ON product_images(product_id);

-- Procedure to generate bulk data efficiently
CREATE PROCEDURE GenerateBulkTestData
    @UserCount INT = 100000,
    @ProductCount INT = 50000,
    @OrderCount INT = 500000,
    @ReviewCount INT = 1000000,
    @AuditLogCount INT = 2000000
AS
BEGIN
    SET NOCOUNT ON;
    
    DECLARE @BatchSize INT = 10000;
    DECLARE @CurrentBatch INT = 0;
    DECLARE @TotalBatches INT;
    DECLARE @StartTime DATETIME2 = SYSDATETIME();
    
    PRINT 'Starting bulk data generation at ' + CAST(@StartTime AS NVARCHAR(50));
    
    -- Generate Users in batches
    PRINT 'Generating ' + CAST(@UserCount AS NVARCHAR(10)) + ' users...';
    SET @TotalBatches = CEILING(@UserCount * 1.0 / @BatchSize);
    SET @CurrentBatch = 0;
    
    WHILE @CurrentBatch < @TotalBatches
    BEGIN
        DECLARE @StartId INT = @CurrentBatch * @BatchSize + 1;
        DECLARE @EndId INT = CASE 
            WHEN (@CurrentBatch + 1) * @BatchSize > @UserCount 
            THEN @UserCount 
            ELSE (@CurrentBatch + 1) * @BatchSize 
        END;
        
        WITH NumberSequence AS (
            SELECT @StartId as num
            UNION ALL
            SELECT num + 1
            FROM NumberSequence
            WHERE num < @EndId
        )
        INSERT INTO users (username, email)
        SELECT 
            'user_' + CAST(num AS NVARCHAR(10)) + '_' + CAST(CHECKSUM(NEWID()) AS NVARCHAR(10)),
            'user_' + CAST(num AS NVARCHAR(10)) + '_' + CAST(CHECKSUM(NEWID()) AS NVARCHAR(10)) + '@example.com'
        FROM NumberSequence
        OPTION (MAXRECURSION 0);
        
        SET @CurrentBatch = @CurrentBatch + 1;
        IF @CurrentBatch % 10 = 0
            PRINT '  Users: ' + CAST(@CurrentBatch AS NVARCHAR(10)) + '/' + CAST(@TotalBatches AS NVARCHAR(10)) + ' batches completed';
    END;
    
    -- Generate Products with large descriptions
    PRINT 'Generating ' + CAST(@ProductCount AS NVARCHAR(10)) + ' products...';
    SET @TotalBatches = CEILING(@ProductCount * 1.0 / @BatchSize);
    SET @CurrentBatch = 0;
    
    WHILE @CurrentBatch < @TotalBatches
    BEGIN
        SET @StartId = @CurrentBatch * @BatchSize + 1;
        SET @EndId = CASE 
            WHEN (@CurrentBatch + 1) * @BatchSize > @ProductCount 
            THEN @ProductCount 
            ELSE (@CurrentBatch + 1) * @BatchSize 
        END;
        
        WITH NumberSequence AS (
            SELECT @StartId as num
            UNION ALL
            SELECT num + 1
            FROM NumberSequence
            WHERE num < @EndId
        )
        INSERT INTO products (name, description, price, stock)
        SELECT 
            'Product_' + CAST(num AS NVARCHAR(10)) + '_' + LEFT(CAST(NEWID() AS NVARCHAR(36)), 8),
            'Detailed description for product ' + CAST(num AS NVARCHAR(10)) + '. ' +
            REPLICATE('Lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor incididunt ut labore et dolore magna aliqua. Ut enim ad minim veniam, quis nostrud exercitation ullamco laboris. ', 5) +
            'Specification details: ' + REPLICATE('Technical specification data for the product including dimensions, weight, materials, and manufacturing details. ', 3),
            ROUND(RAND(CHECKSUM(NEWID())) * 2000 + 10, 2),
            ABS(CHECKSUM(NEWID())) % 1000 + 1
        FROM NumberSequence
        OPTION (MAXRECURSION 0);
        
        SET @CurrentBatch = @CurrentBatch + 1;
        IF @CurrentBatch % 10 = 0
            PRINT '  Products: ' + CAST(@CurrentBatch AS NVARCHAR(10)) + '/' + CAST(@TotalBatches AS NVARCHAR(10)) + ' batches completed';
    END;
    
    -- Generate Orders
    PRINT 'Generating ' + CAST(@OrderCount AS NVARCHAR(10)) + ' orders...';
    SET @TotalBatches = CEILING(@OrderCount * 1.0 / @BatchSize);
    SET @CurrentBatch = 0;
    
    WHILE @CurrentBatch < @TotalBatches
    BEGIN
        SET @StartId = @CurrentBatch * @BatchSize + 1;
        SET @EndId = CASE 
            WHEN (@CurrentBatch + 1) * @BatchSize > @OrderCount 
            THEN @OrderCount 
            ELSE (@CurrentBatch + 1) * @BatchSize 
        END;
        
        INSERT INTO orders (user_id, total_amount, order_date)
        SELECT 
            (ABS(CHECKSUM(NEWID())) % @UserCount) + 1,
            ROUND(RAND(CHECKSUM(NEWID())) * 5000 + 50, 2),
            DATEADD(day, -ABS(CHECKSUM(NEWID())) % 365, SYSDATETIMEOFFSET())
        FROM master.dbo.spt_values s1, master.dbo.spt_values s2
        WHERE s1.type = 'P' AND s2.type = 'P'
        AND s1.number * 2048 + s2.number BETWEEN @StartId AND @EndId;
        
        SET @CurrentBatch = @CurrentBatch + 1;
        IF @CurrentBatch % 10 = 0
            PRINT '  Orders: ' + CAST(@CurrentBatch AS NVARCHAR(10)) + '/' + CAST(@TotalBatches AS NVARCHAR(10)) + ' batches completed';
    END;
    
    -- Generate Product Reviews with substantial text
    PRINT 'Generating ' + CAST(@ReviewCount AS NVARCHAR(10)) + ' product reviews...';
    SET @TotalBatches = CEILING(@ReviewCount * 1.0 / @BatchSize);
    SET @CurrentBatch = 0;
    
    WHILE @CurrentBatch < @TotalBatches
    BEGIN
        SET @StartId = @CurrentBatch * @BatchSize + 1;
        SET @EndId = CASE 
            WHEN (@CurrentBatch + 1) * @BatchSize > @ReviewCount 
            THEN @ReviewCount 
            ELSE (@CurrentBatch + 1) * @BatchSize 
        END;
        
        INSERT INTO product_reviews (product_id, user_id, rating, title, review_text, helpful_votes, created_at)
        SELECT 
            (ABS(CHECKSUM(NEWID())) % @ProductCount) + 1,
            (ABS(CHECKSUM(NEWID())) % @UserCount) + 1,
            (ABS(CHECKSUM(NEWID())) % 5) + 1,
            'Review Title ' + CAST(s1.number * 2048 + s2.number AS NVARCHAR(10)),
            'This is a comprehensive review of the product. ' +
            REPLICATE('I have been using this product for several months now and I must say that it exceeds my expectations in many ways. The quality is outstanding and the value for money is excellent. ', 3) +
            'Additional detailed feedback: ' +
            REPLICATE('The customer service experience was also remarkable, with quick response times and professional support staff. I would definitely recommend this product to others. ', 2) +
            'Final thoughts and recommendations follow here with more detailed analysis of the product features and performance characteristics.',
            ABS(CHECKSUM(NEWID())) % 100,
            DATEADD(day, -ABS(CHECKSUM(NEWID())) % 180, SYSDATETIMEOFFSET())
        FROM master.dbo.spt_values s1, master.dbo.spt_values s2
        WHERE s1.type = 'P' AND s2.type = 'P'
        AND s1.number * 2048 + s2.number BETWEEN @StartId AND @EndId;
        
        SET @CurrentBatch = @CurrentBatch + 1;
        IF @CurrentBatch % 10 = 0
            PRINT '  Reviews: ' + CAST(@CurrentBatch AS NVARCHAR(10)) + '/' + CAST(@TotalBatches AS NVARCHAR(10)) + ' batches completed';
    END;
    
    -- Generate Audit Logs with JSON-like data
    PRINT 'Generating ' + CAST(@AuditLogCount AS NVARCHAR(10)) + ' audit logs...';
    SET @TotalBatches = CEILING(@AuditLogCount * 1.0 / @BatchSize);
    SET @CurrentBatch = 0;
    
    WHILE @CurrentBatch < @TotalBatches
    BEGIN
        SET @StartId = @CurrentBatch * @BatchSize + 1;
        SET @EndId = CASE 
            WHEN (@CurrentBatch + 1) * @BatchSize > @AuditLogCount 
            THEN @AuditLogCount 
            ELSE (@CurrentBatch + 1) * @BatchSize 
        END;
        
        INSERT INTO audit_logs (user_id, action_type, table_name, record_id, old_values, new_values, ip_address, user_agent, timestamp)
        SELECT 
            (ABS(CHECKSUM(NEWID())) % @UserCount) + 1,
            CASE (ABS(CHECKSUM(NEWID())) % 4) 
                WHEN 0 THEN 'CREATE'
                WHEN 1 THEN 'UPDATE' 
                WHEN 2 THEN 'DELETE'
                ELSE 'VIEW'
            END,
            CASE (ABS(CHECKSUM(NEWID())) % 4)
                WHEN 0 THEN 'users'
                WHEN 1 THEN 'products'
                WHEN 2 THEN 'orders'
                ELSE 'order_items'
            END,
            ABS(CHECKSUM(NEWID())) % 100000 + 1,
            '{"field1":"old_value_' + CAST(s1.number * 2048 + s2.number AS NVARCHAR(10)) + '","field2":"' + 
            REPLICATE('old_data_content_with_substantial_length_', 2) + '","timestamp":"' + CAST(SYSDATETIMEOFFSET() AS NVARCHAR(50)) + '"}',
            '{"field1":"new_value_' + CAST(s1.number * 2048 + s2.number AS NVARCHAR(10)) + '","field2":"' + 
            REPLICATE('new_data_content_with_substantial_length_', 2) + '","timestamp":"' + CAST(SYSDATETIMEOFFSET() AS NVARCHAR(50)) + '"}',
            CAST((ABS(CHECKSUM(NEWID())) % 255) AS NVARCHAR(3)) + '.' + 
            CAST((ABS(CHECKSUM(NEWID())) % 255) AS NVARCHAR(3)) + '.' + 
            CAST((ABS(CHECKSUM(NEWID())) % 255) AS NVARCHAR(3)) + '.' + 
            CAST((ABS(CHECKSUM(NEWID())) % 255) AS NVARCHAR(3)),
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/91.0.4472.124 Safari/537.36 - Session:' + CAST(NEWID() AS NVARCHAR(36)),
            DATEADD(minute, -ABS(CHECKSUM(NEWID())) % 525600, SYSDATETIMEOFFSET()) -- Random time within last year
        FROM master.dbo.spt_values s1, master.dbo.spt_values s2
        WHERE s1.type = 'P' AND s2.type = 'P'
        AND s1.number * 2048 + s2.number BETWEEN @StartId AND @EndId;
        
        SET @CurrentBatch = @CurrentBatch + 1;
        IF @CurrentBatch % 10 = 0
            PRINT '  Audit Logs: ' + CAST(@CurrentBatch AS NVARCHAR(10)) + '/' + CAST(@TotalBatches AS NVARCHAR(10)) + ' batches completed';
    END;
    
    -- Generate Product Images with binary data to increase size
    PRINT 'Generating product images...';
    INSERT INTO product_images (product_id, image_url, alt_text, display_order, image_data)
    SELECT 
        product_id,
        'https://images.example.com/product_' + CAST(product_id AS NVARCHAR(10)) + '_' + CAST(ROW_NUMBER() OVER(PARTITION BY product_id ORDER BY NEWID()) AS NVARCHAR(2)) + '.jpg',
        'Product image for ' + name,
        ROW_NUMBER() OVER(PARTITION BY product_id ORDER BY NEWID()),
        CAST(REPLICATE('Binary image data simulation content - this represents actual image binary data that would normally be much larger. ', 50) + 
             CAST(NEWID() AS NVARCHAR(36)) + CAST(NEWID() AS NVARCHAR(36)) AS VARBINARY(MAX))
    FROM products p
    CROSS JOIN (SELECT 1 as img_num UNION SELECT 2 UNION SELECT 3) imgs
    WHERE p.product_id <= @ProductCount / 10; -- Only add images to 10% of products to control size
    
    DECLARE @EndTime DATETIME2 = SYSDATETIME();
    DECLARE @Duration INT = DATEDIFF(second, @StartTime, @EndTime);
    
    PRINT 'Bulk data generation completed at ' + CAST(@EndTime AS NVARCHAR(50));
    PRINT 'Total duration: ' + CAST(@Duration AS NVARCHAR(10)) + ' seconds';
    
    -- Print summary statistics
    PRINT '';
    PRINT 'Data Generation Summary:';
    PRINT '=======================';
    SELECT 'users' as table_name, COUNT(*) as record_count FROM users
    UNION ALL
    SELECT 'products', COUNT(*) FROM products
    UNION ALL  
    SELECT 'orders', COUNT(*) FROM orders
    UNION ALL
    SELECT 'order_items', COUNT(*) FROM order_items
    UNION ALL
    SELECT 'product_reviews', COUNT(*) FROM product_reviews
    UNION ALL
    SELECT 'audit_logs', COUNT(*) FROM audit_logs
    UNION ALL
    SELECT 'product_images', COUNT(*) FROM product_images;
    
END;

