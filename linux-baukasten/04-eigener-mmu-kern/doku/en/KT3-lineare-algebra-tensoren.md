# KT3 – Linear Algebra and Tensors for ML

Neural networks are 95 % linear algebra – a handful of matrices that you multiply.
This appendix gives the toolkit you need to follow along with [T0](T0-einfuehrung-tensorflow.md),
[T1](T1-modell-erstellen.md) and the NPU math – compact, with numbers, without
prior knowledge.

## KT3.1 – The Four Objects

| Object | Dimension | Example | In TF/NumPy |
|---|---|---|---|
| **Scalar** | 0D | `3.14` | `shape ()` |
| **Vector** | 1D | `[1, 2, 3]` | `shape (3,)` |
| **Matrix** | 2D | `[[1,2],[3,4]]` | `shape (2,2)` |
| **Tensor** | nD | an image batch `[32,28,28,1]` | `shape (32,28,28,1)` |

"Tensor" is simply the umbrella term for a grid of numbers with any number of axes. A
number, a vector, a matrix are special cases. The **shape** is the tuple of the
axis lengths – the single most important property.

## KT3.2 – The Dot Product (Scalar Product)

Two vectors of equal length → one number:
```
a·b = Σ aᵢ·bᵢ
[1,2,3]·[4,5,6] = 1·4 + 2·5 + 3·6 = 4+10+18 = 32
```
**This is the operation that a neuron computes** (`z = w·x + b`) and that our NPU casts into
hardware ([T4](T4-npu-hardware.md)). Remember it as *the* fundamental building block.

## KT3.3 – Matrix × Vector (a Whole Layer)

An `m×n` matrix times an `n`-vector → an `m`-vector. Each **row** of the matrix forms a
dot product with the vector:
```
[ 1 2 3 ] [1]   [1·1+2·0+3·2]   [7]
[ 4 5 6 ]·[0] = [4·1+5·0+6·2] = [16]
          [2]
```
A dense layer with `m` neurons and `n` inputs is **exactly** a matrix×vector: row
`i` are the weights of neuron `i`. That is why "a layer" in Keras is at its core a matrix.

## KT3.4 – Matrix × Matrix (a Whole Batch)

`(m×k)·(k×n) = (m×n)`. Element `(i,j)` is the dot product of row `i` on the left and column
`j` on the right. **Rule:** inner dimensions must match (`k=k`), outer ones form the result.
```
[1 2] [5 6]   [1·5+2·7  1·6+2·8]   [19 22]
[3 4]·[7 8] = [3·5+4·7  3·6+4·8] = [43 50]
```
If instead of one image you send a **batch** of `B` images through a layer, matrix×vector
becomes matrix×matrix – the additional column axis is the batch. That is the
reason GPUs fit so well: a large matrix product can be massively parallelized.

## KT3.5 – Transposing, the Identity Matrix, Axes

- **Transposing** `Aᵀ`: swap rows and columns. `[[1,2,3]]ᵀ = [[1],[2],[3]]`. It shows
  up in backpropagation ([KT2](KT2-backpropagation-herleitung.md), BP2) as `W ᵀ`.
- **Identity matrix** `I`: 1 on the diagonal, 0 elsewhere; `A·I = A` (the "times 1" of matrices).
- **Axes (axis):** `axis=0` runs over rows (the batch axis), `axis=1` over columns.
  `A.sum(axis=0)` sums each column → a row vector. Many Keras errors are in
  truth axis mix-ups.

## KT3.6 – Broadcasting (the Quiet Workhorse)

Often you want to add the same vector to every row of a matrix – the bias. NumPy/TF
"stretch" (broadcast) the smaller shape automatically, without copying:
```
[[1,2,3],      [10,20,30]      [[11,22,33],
 [4,5,6]]  +   (wird auf    =   [14,25,36]]
               beide Zeilen
               angewandt)
```
Rule: shapes are compared from the right; an axis of length 1 (or missing) is
stretched. `z = W·x + b` uses exactly this when `x` is a batch.

## KT3.7 – Norms and Distances

The **length** of a vector (L2 norm) measures "how big":
```
‖v‖₂ = √(Σ vᵢ²)      ‖[3,4]‖ = √(9+16) = 5
```
Weight norms show up in **regularization** (penalize large weights → against
overfitting). Distances (`‖a−b‖`) measure similarity – the basis of clustering and
k-nearest-neighbors.

## KT3.8 – `einsum`: One Tool for Everything

Almost every tensor operation can be written with the Einstein summation convention:
```python
np.einsum('ij,j->i',  W, x)        # Matrix×Vektor
np.einsum('ik,kj->ij', A, B)       # Matrix×Matrix
np.einsum('bij,bjk->bik', A, B)    # Batch-Matrixprodukt
```
The letters are axis names; repeated letters are summed over, those to the right of the
`->` remain. Whoever can read `einsum` understands every tensor equation – it is the
most precise shorthand in the field.

## KT3.9 – From the Math to the NPU

The bridge to [T4](T4-npu-hardware.md): our NPU computes **one dot product per call**
(KT3.2). A dense layer (KT3.3) is `m` such calls, a convolution
([KT4](KT4-faltung-im-detail.md)) many. The CPU orchestrates the matrix out of
dot products; the NPU accelerates the hot core. Linear algebra is thus not
abstract – it is the exact map of what runs on which hardware.

> 🦣 **The lesson of this appendix.** Vector, matrix, tensor; dot product, matrix×vector,
> matrix×matrix; transposing and broadcasting – that is the entire vocabulary with which a
> neural network speaks. Everything else is variations on the **dot product**, the
> one building block that our hardware can do.
