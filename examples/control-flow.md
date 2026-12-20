# Control flow graph

Basic blocks of a loop that sums an array, with `continue` and `break`.

```mermaid
flowchart TD
    entry([entry]) --> B0["B0<br/>i = 0<br/>sum = 0"]
    B0 --> B1{"B1<br/>i < n ?"}
    B1 -- true --> B2{"B2<br/>a[i] < 0 ?"}
    B1 -- false --> B9["B9<br/>return sum"]
    B2 -- true --> B3["B3<br/>neg++"]
    B2 -- false --> B4{"B4<br/>a[i] == 0 ?"}
    B3 --> B8
    B4 -- true --> B5["B5<br/>continue"]
    B4 -- false --> B6{"B6<br/>a[i] > limit ?"}
    B5 --> B8
    B6 -- true --> B7["B7<br/>break"]
    B6 -- false --> B10["B10<br/>sum += a[i]"]
    B10 --> B8["B8<br/>i++"]
    B8 --> B1
    B7 --> B11{"B11<br/>neg > 0 ?"}
    B11 -- true --> B12["B12<br/>log(neg)"]
    B11 -- false --> B9
    B12 --> B9
    B9 --> exit([exit])
```

