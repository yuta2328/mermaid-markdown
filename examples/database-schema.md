# Database schema

An online shop: customers, orders, products and payments.

```mermaid
erDiagram
    CUSTOMER ||--o{ ORDER : places
    CUSTOMER ||--o{ ADDRESS : has
    ORDER ||--|{ ORDER_ITEM : contains
    PRODUCT ||--o{ ORDER_ITEM : includes
    CATEGORY ||--o{ PRODUCT : groups
    CATEGORY |o--o{ CATEGORY : parent
    ORDER ||--o| PAYMENT : settles
    ORDER }o--|| ADDRESS : delivery
    PRODUCT ||--|| INVENTORY : stock

    CUSTOMER {
        int id PK
        string email UK
        string name
        datetime created_at
    }
    ADDRESS {
        int id PK
        int customer_id FK
        string street
        string city
        string postal_code
        string country
    }
    ORDER {
        int id PK
        int customer_id FK
        int address_id FK
        string status
        decimal total
        datetime ordered_at
    }
    ORDER_ITEM {
        int order_id PK, FK
        int product_id PK, FK
        int quantity
        decimal unit_price
    }
    PRODUCT {
        int id PK
        int category_id FK
        string sku UK
        string name
        decimal price
    }
    CATEGORY {
        int id PK
        int parent_id FK
        string name
    }
    PAYMENT {
        int id PK
        int order_id FK
        string method
        decimal amount
        datetime paid_at
    }
    INVENTORY {
        int product_id PK, FK
        int quantity
        int reserved
    }
```
