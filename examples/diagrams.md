# Diagrams

Each block below should be shown as a diagram.

## Flowchart

```mermaid
flowchart LR
    A[Write] --> B[Render] --> C[View]
```

## Sequence diagram

```mermaid
sequenceDiagram
    participant E as Emacs
    participant M as mmdr
    E->>M: Mermaid source
    M-->>E: SVG image
```

## Class diagram

```mermaid
classDiagram
    class Block {
        +source
        +render()
    }
    class Image
    Block --> Image
```

## State diagram

```mermaid
stateDiagram-v2
    [*] --> Text
    Text --> Image: render
    Image --> Text: toggle
```

## Pie chart

```mermaid
pie title Time spent
    "Writing" : 60
    "Drawing" : 10
    "Reading" : 30
```
