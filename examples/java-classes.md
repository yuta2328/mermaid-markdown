# Java class diagram

An abstract base class, interfaces, enums, and a service.

```mermaid
classDiagram
    direction TB

    class OrderRepository {
        <<interface>>
        +findById(Long id) Optional<Order>
        +findByUser(User u) List<Order>
        +save(Order o) Order
    }

    class AbstractEntity {
        <<abstract>>
        #Long id
        #Instant createdAt
        +getId() Long
        +equals(Object o) boolean
        +hashCode() int
    }

    class User {
        -String email
        -String passwordHash
        -Set<Role> roles
        +hasRole(Role role) boolean
    }

    class Order {
        -OrderStatus status
        -List<OrderLine> lines
        +addLine(Product p, int qty) void
        +total() BigDecimal
        +cancel() void
    }

    class OrderLine {
        -Product product
        -int quantity
        +subtotal() BigDecimal
    }

    class Product {
        -String sku
        -BigDecimal price
    }

    class Role {
        <<enumeration>>
        ADMIN
        CUSTOMER
    }

    class OrderStatus {
        <<enumeration>>
        NEW
        PAID
        SHIPPED
        CANCELLED
    }

    class OrderService {
        -OrderRepository orders
        -PaymentGateway gateway
        +placeOrder(User u, Cart c) Order
        +cancel(Long orderId) void
    }

    class PaymentGateway {
        <<interface>>
        +charge(Order o) PaymentResult
    }

    class StripeGateway {
        -String apiKey
        +charge(Order o) PaymentResult
    }

    AbstractEntity <|-- User
    AbstractEntity <|-- Order
    AbstractEntity <|-- Product
    Order "1" *-- "1..*" OrderLine
    OrderLine "*" --> "1" Product
    User "1" --> "*" Order : places
    User --> Role
    Order --> OrderStatus
    PaymentGateway <|.. StripeGateway
    OrderService --> OrderRepository
    OrderRepository ..> Order
    OrderService o-- PaymentGateway
```
