# Medição de desempenho — versão OpenMP

Linha de base para a versão CUDA (branch `dev-cuda`): quanto `op()` e `op_pd()`
levam hoje e onde o tempo vai. Medido em 2026-12-17.

## Como reproduzir

Da raiz do repositório, com o pacote instalado (`R CMD INSTALL .`):

```bash
Rscript bench/bench-openmp.R            # n = 1e6, 1e7, 1e8 — ~12 min
Rscript bench/bench-openmp.R --rapido   # só n = 1e6 — segundos
Rscript bench/gera-referencia.R         # saídas de referência (abaixo)
```

| Arquivo | Conteúdo |
|---|---|
| `bench-openmp.R` | a medição |
| `gera-referencia.R` | gera `resultados/referencia-openmp.rds` |
| `resultados/openmp.csv` | os 60 tempos desta rodada (`funcao, n, D, threads, seg`) |
| `resultados/openmp.log` | a saída da rodada |

## Ambiente

| | |
|---|---|
| Máquina | `insightcluster09` |
| CPU | Intel Core i7-10700 — 8 núcleos físicos, 16 threads, até 4,8 GHz |
| RAM | 125 GB |
| Sistema | Ubuntu 24.04.5 |
| R | 4.6.2, Rcpp 1.1.2 |
| Compilador | g++ 13.3, `-O2 -fopenmp` (flags padrão do R) |
| Código | commit `ba1fb38` |

## Método

- Série `rnorm(n)` com semente 1; `tau = 1`; D = 3 e 6.
- Threads: 1, 2, 4, 8, 16.
- Mediana do tempo decorrido (`system.time()["elapsed"]`) de 7 repetições para
  n = 10⁶, 3 para 10⁷ e 2 para 10⁸, com `gc()` antes de cada uma.
- A máquina estava ociosa (carga < 0,5) e a GPU livre.

## Resultados

Tempos em 10⁸ pontos:

| Função | D | 1 | 2 | 4 | 8 | 16 | Ganho (8 threads) |
|---|---|---|---|---|---|---|---|
| `op` | 3 | 13,7 s | 8,4 s | 5,8 s | **4,5 s** | 4,7 s | 3,0× |
| `op` | 6 | 21,9 s | 13,1 s | 8,5 s | **6,2 s** | 6,4 s | 3,6× |
| `op_pd` | 3 | 21,0 s | 16,0 s | 13,4 s | **12,0 s** | 12,2 s | 1,7× |
| `op_pd` | 6 | 36,0 s | 27,1 s | 22,6 s | **20,4 s** | 20,3 s | 1,8× |

Em 10⁶ e 10⁷ pontos os ganhos são praticamente os mesmos, e os tempos crescem
em proporção a n (ver `resultados/openmp.csv`).

1. **O ganho para em 8 threads.** Com 16 o tempo fica igual ou piora: são 8
   núcleos físicos, e as duas threads de cada núcleo disputam as mesmas
   unidades de cálculo.
2. **`op` fica limitado a ~3,5×** com 8 núcleos, e **`op_pd` a ~1,75×**.

## Onde vai o tempo

Ajustando `T(t) = S + P/t` aos tempos de 1 e 2 threads (S = parte serial,
P = parte paralela), o modelo prevê os tempos de 4 e 8 threads com erro de
até ~4%. Em 10⁸ pontos, D = 3:

| Etapa | Onde está | Paralela? | Tempo |
|---|---|---|---|
| Cálculo dos padrões ordinais (`pattern_c` por janela) | `op()` | sim | ~10,5 s com 1 thread, ~1,3 s com 8 |
| Cópia da série (`Rcpp::as`) e conversão dos símbolos para texto do R (`Rcpp::wrap`) | `op()` | não | ~3,1 s |
| Contagem dos padrões num `std::map<std::string, int>` | `op_freq()`, chamada por `op_pd()` | não | ~7,5 s |

Com D = 6 a parte serial do `op()` sobe para ~4,2 s (textos maiores).

Com 8 threads, **~88% do tempo do `op_pd()` é serial** (10,6 s de 12,0 s).

## O que isso significa para a versão CUDA

- **Levar só o cálculo dos padrões para a GPU quase não ajuda o `op_pd()`.**
  Mesmo com cálculo instantâneo, ele não passaria de ~10,6 s (hoje, 12,0 s com
  8 threads).
- **O ganho grande vem de não produzir texto.** Calcular cada padrão como
  número (o índice da permutação, 0 a D!−1) e contar na própria GPU, num
  histograma de D! posições. Só as D! contagens voltam para a CPU, em vez de
  10⁸ textos.
- **`op()` precisa devolver um texto por janela,** então a conversão continua
  na CPU e o teto de ganho dele é bem menor. Uma variante que devolva os
  índices inteiros resolveria isso para quem não precisa dos textos.
- **A cópia da série para a GPU** (10⁸ `double` = 800 MB) passa pelo PCIe e
  entra na conta: medir separadamente na versão CUDA.

## Saídas de referência

`gera-referencia.R` grava `resultados/referencia-openmp.rds` (~9 MB, **fora
do git** porque é determinístico):

- as séries usadas: `x_1e5` e `x_1e6` (`rnorm`, semente 2026);
- `op`: a saída de `op(x_1e5, D, tau, threads = 1)`;
- `op_pd`: a saída de `op_pd(x_1e6, D, tau, threads = 1)`;
- para D = 3..6 e tau = 1, 3 (chaves `D3_tau1`, …, `D6_tau3`).

A versão CUDA deve dar resultado **idêntico** (`identical()`), não só
próximo: os padrões são inteiros, não há arredondamento envolvido.

Também conferido: `op()` dá saída idêntica com 1, 2, 4, 8 e 16 threads para
D = 3..6, tau = 1, 3, n = 10⁵.
