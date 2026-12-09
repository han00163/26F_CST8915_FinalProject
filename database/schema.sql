-- Orders: one row per order
CREATE TABLE dbo.orders (
    order_id      INT IDENTITY(1,1) PRIMARY KEY,   -- SQL assigns unique IDs (fixes the random-ID collision problem)
    customer_id   NVARCHAR(50)  NOT NULL,
    status        TINYINT       NOT NULL DEFAULT 0, -- 0 = Pending, 1 = Processing, 2 = Complete (matches the Go Status values)
    placed_at     DATETIME2(3)  NOT NULL,           -- UTC, set by order-service
    fulfilled_at  DATETIME2(3)  NULL,               -- UTC, set by SQL when status becomes Complete
    CONSTRAINT CK_orders_status    CHECK (status IN (0, 1, 2)),
    CONSTRAINT CK_orders_fulfilled CHECK (fulfilled_at IS NULL OR fulfilled_at >= placed_at)
);

-- Order items: one row per product in an order
CREATE TABLE dbo.order_items (
    order_item_id INT IDENTITY(1,1) PRIMARY KEY,
    order_id      INT           NOT NULL
        REFERENCES dbo.orders(order_id) ON DELETE CASCADE,
    product_id    INT           NOT NULL,
    quantity      INT           NOT NULL CHECK (quantity > 0),
    price         DECIMAL(10,2) NOT NULL CHECK (price >= 0)
);

-- Speeds up "get pending orders" (store-admin) and the analytics query
CREATE INDEX IX_orders_status ON dbo.orders(status) INCLUDE (placed_at, fulfilled_at);
CREATE INDEX IX_order_items_order_id ON dbo.order_items(order_id);

