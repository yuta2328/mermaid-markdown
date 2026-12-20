# Sequence diagram

Placing an order: session check, stock lock, payment, and commit or rollback.

```mermaid
sequenceDiagram
    autonumber
    actor U as User
    participant B as Browser
    participant A as API Server
    participant C as Cache
    participant D as Database
    participant P as Payment Service

    U->>B: Click "Place order"
    B->>A: POST /orders
    A->>C: GET session
    C-->>A: session

    alt session expired
        A-->>B: 401 Unauthorized
        B-->>U: Show login page
    else session valid
        A->>D: BEGIN
        loop each item
            A->>D: SELECT stock FOR UPDATE
            D-->>A: stock
        end
        opt coupon code given
            A->>D: SELECT coupon
            D-->>A: discount
        end
        A->>P: charge(total)
        Note right of P: May take a few seconds
        P-->>A: result
        alt payment succeeded
            A->>D: INSERT order
            A->>D: COMMIT
            A-)C: invalidate cart
        else payment failed
            A->>D: ROLLBACK
        end
            A-->>B: 201 Created / 402 Payment Required
        B-->>U: Show result
    end
```
