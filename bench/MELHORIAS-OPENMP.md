# Melhorias de paralelismo na versão OpenMP

Proposta de mudanças em `op()`, `op_freq()`/`op_pd()` e `op_al()`, a partir da
medição em [`README.md`](README.md). Escrito em 2026-12-17; nada disto foi
implementado ainda.

## Resumo

Com 8 threads, cerca de 88% do tempo do `op_pd()` é gasto em trechos que rodam
numa thread só. Por isso ele fica no máximo 1,75× mais rápido que a versão de
1 thread, e o `op()` fica em 3,5×, numa CPU com 8 núcleos físicos.

Os trechos seriais são três: a cópia da série para um `std::vector`, a
conversão de cada padrão em texto do R e a contagem dos padrões num `std::map`
de textos. Além disso, o cálculo de cada janela aloca memória e copia vetores,
e isso deixa até a parte paralela lenta.

A proposta central é calcular cada padrão como um **número** (o índice da
permutação, de 0 a D!−1) e contar num histograma por thread, sem criar texto.
Os nomes dos padrões só entram na tabela final, com D! linhas. Pela
decomposição medida, o `op_pd()` em 10⁸ pontos deve cair de ~12 s para cerca
de 1 s com 8 threads. É uma estimativa: as mudanças ainda não foram
implementadas.

Há também três trechos que chamam a API do R, ou criam objetos do Rcpp, dentro
da região paralela.

## Medição atual

O ganho para em 8 threads: o `op()` chega a 3,0–3,6× e o `op_pd()` a 1,7–1,8×.
Ambiente e método em [`README.md`](README.md); tempos em
[`resultados/openmp.csv`](resultados/openmp.csv).

Ganho em relação a 1 thread, em 10⁸ pontos, tau = 1:

| Função | D | 2 | 4 | 8 | 16 |
|---|---|---|---|---|---|
| `op` | 3 | 1,63× | 2,36× | **3,02×** | 2,92× |
| `op` | 6 | 1,68× | 2,57× | **3,55×** | 3,45× |
| `op_pd` | 3 | 1,31× | 1,57× | **1,74×** | 1,72× |
| `op_pd` | 6 | 1,32× | 1,59× | **1,76×** | 1,77× |

Com 16 threads o tempo não melhora: as duas threads de cada núcleo disputam as
mesmas unidades de cálculo. Em 10⁶ e 10⁷ pontos os ganhos são os mesmos.

### Onde vai o tempo

Ajustando T(t) = S + P/t aos tempos com 1 e 2 threads (S = parte serial,
P = parte paralela), o modelo prevê os tempos com 4 e 8 threads com erro de até
4%. Em 10⁸ pontos, D = 3:

| Etapa | Arquivo | Paralela? | Tempo |
|---|---|---|---|
| Cálculo dos padrões (`pattern_c` por janela) | `src/op.cpp` | sim | 10,5 s com 1 thread; 1,3 s com 8 |
| Cópia da série (`Rcpp::as`) e conversão para texto do R (`Rcpp::wrap`) | `src/op.cpp` | não | 3,1 s |
| Contagem num `std::map<std::string, int>` | `src/op_freq.cpp` | não | 7,5 s |

Com D = 6, a parte serial do `op()` sobe para ~4,2 s. Com 8 threads, as duas
etapas seriais somam 10,6 s dos 12,0 s do `op_pd()`.

## Melhorias propostas

As quatro mudanças abaixo seguem a ordem do ganho esperado. As três primeiras
dependem da mesma função auxiliar, `padrao_indice`, descrita no item 1.

### 1. Calcular o padrão como índice, sem alocar memória

Hoje, para cada janela, o `op()` copia a janela para um `vector<double>`, passa
esse vetor **por valor** a `pattern_c`, que o passa por valor a `orderp_c`. Ali
são alocados mais um `vector<bool>` e um `vector<double>`, a ordenação é por
seleção (O(D²)) e o resultado vira texto com `std::to_string`. São quatro
alocações e duas cópias por janela, cerca de 105 ns cada com 1 thread. Com
várias threads, todas disputam o alocador de memória.

A proposta é calcular direto o índice lexicográfico do padrão (0 a D!−1), com
arranjos fixos na pilha:

```cpp
// índice lexicográfico (0..D!-1) do padrão da janela que começa em s
static inline int padrao_indice(const double *x, long s, int D, int tau,
                                const int *fat)
{
    int ord[MAX_D];   // ord[k] = posição do k-ésimo menor valor da janela
    for (int k = 0; k < D; k++) {
        double v = x[s + (long)k * tau];
        int p = k;
        // inserção estável: entre valores iguais, o que aparece antes
        // vem primeiro, como em orderp_c
        while (p > 0 && v < x[s + (long)ord[p - 1] * tau]) {
            ord[p] = ord[p - 1];
            p--;
        }
        ord[p] = k;
    }
    int idx = 0;      // código de Lehmer de ord
    for (int i = 0; i < D; i++) {
        int menores = 0;
        for (int j = i + 1; j < D; j++) menores += ord[j] < ord[i];
        idx += menores * fat[D - 1 - i];   // fat[k] = k!
    }
    return idx;
}
```

A ordem dos índices é a ordem lexicográfica das permutações, a mesma que o
`op_empty()` já produz com `std::next_permutation`. Uma tabela com os D! nomes
(`"123"`, `"132"`, …) converte índice em nome quando for preciso.

### 2. `op_freq()` e `op_pd()`: histograma por thread, sem texto

Hoje o `op_pd()` chama o `op()`, que gera n textos e os converte para o R. Em
seguida, o `op_freq()` converte cada texto de volta e conta num
`std::map<std::string, int>`, numa thread só. Pela medição, esses dois passos
são 10,6 s dos 12,0 s com 8 threads.

Com o índice, cada thread soma num vetor próprio de D! contadores, e os vetores
são somados no fim:

```cpp
const double *px = REAL(x);            // lido direto do R, sem cópia
std::vector<long> total(nfat, 0);      // nfat = D!
#pragma omp parallel num_threads(threads)
{
    std::vector<long> local(nfat, 0);
    #pragma omp for schedule(static)
    for (long s = 0; s < sym_num; s++)
        local[padrao_indice(px, s, D, tau, fat)]++;
    #pragma omp critical
    for (int k = 0; k < nfat; k++) total[k] += local[k];
}
// total[k] é a frequência do k-ésimo padrão em ordem lexicográfica
```

Nenhum texto é criado; os nomes só entram na tabela final, com D! linhas. O
caminho em que `op_freq()` recebe textos já calculados (`STRSXP`) continua como
está. O `#pragma omp for` também dispensa a divisão manual feita por
`par_op_limits()`.

### 3. `op()`: ler a série sem cópia e reaproveitar os D! textos

O `op()` precisa devolver um texto por janela, mas o trabalho serial pode cair
muito:

- **Sem cópia da série.** Ler com `REAL(x)` em vez de copiar para um
  `std::vector` com `Rcpp::as`. Ler a memória de um vetor do R nas threads é
  seguro; o que não é seguro é criar ou alterar objetos do R.
- **Índices em paralelo.** Gravar os índices num vetor de inteiros, preenchido
  em paralelo com `padrao_indice`.
- **Textos reaproveitados.** Na volta, criar os D! textos do R uma vez e só
  apontar para eles:

```cpp
StringVector nomes = ...;              // os D! nomes, criados uma vez
StringVector out(sym_num);
for (long s = 0; s < sym_num; s++)     // serial, mas só copia ponteiros
    SET_STRING_ELT(out, s, STRING_ELT(nomes, idx[s]));
```

Hoje o `Rcpp::wrap` cria n textos e procura cada um no cache global de textos
do R. Esse é o grosso dos ~3,1 s seriais.

Uma função que devolva só os índices inteiros (1 a D!) seria totalmente
paralela. O pacote já tem `op_ind()` em R, que converte textos em índices. Uma
versão em C++ que receba a série serviria a quem não precisa dos textos.

### 4. `op_al()`: matriz de transições por thread

O `op_al()`, usado por `op_tm()` e `op_tg()`, conta transições entre padrões
num `std::map` de `std::map` de textos, numa thread só. Com índices, cada
thread soma numa matriz de D! × D! contadores e as matrizes são somadas no fim;
os pares com contagem zero ficam de fora da saída, como hoje.

| D | D! | Matriz por thread (inteiros de 4 bytes) |
|---|---|---|
| 5 | 120 | 56 KB |
| 6 | 720 | 2,0 MB |
| 7 | 5.040 | 97 MB |
| 8 | 40.320 | 6,1 GB |

Até D = 6 a matriz densa cabe com folga; a partir de D = 7 vale outra estrutura
(por exemplo, ordenar os pares de índices e contar).

## Correções de segurança

A API do R não é segura para uso em paralelo: chamá-la fora da thread principal
pode corromper o estado do R ou derrubar a sessão. Três trechos fazem isso hoje.

| Onde | O que acontece | Correção |
|---|---|---|
| `op()` com `debug = TRUE` (`src/op.cpp`) | Cada thread chama `Rprintf` e `Rcout` dentro da região paralela | Gravar os limites e tempos de cada thread num vetor e imprimir depois da região paralela |
| `par_info()` (`src/par_info.cpp`) | O `Rprintf` está dentro de `#pragma omp parallel`; numa CPU de 16 threads imprime a mesma linha 16 vezes | Chamar `omp_get_max_threads()` e `omp_get_num_procs()` fora da região paralela e imprimir uma vez |
| `pattern_c()` (`src/pattern_c.cpp`) | Devolve um `Rcpp::String`, criado dentro das threads. Funciona hoje porque o texto não chega a virar objeto do R ali dentro, mas depende de detalhes internos do Rcpp | Some com o item 1 das melhorias; se `pattern_c` continuar existindo, devolver `std::string` |

As três correções são independentes das melhorias de desempenho e podem entrar
antes.

## Validação e limites

Como os padrões são inteiros, a versão nova tem de dar resultado **idêntico**
(`identical()`) ao atual, não apenas próximo.

### Conferir

1. **Contra a referência.** `bench/gera-referencia.R` grava as saídas atuais
   com 1 thread: `op()` em 10⁵ pontos e `op_pd()` em 10⁶ pontos, para D = 3 a 6
   e tau = 1 e 3. A versão nova tem de reproduzir todas.
2. **Entre números de threads.** A saída com 1, 2, 4, 8 e 16 threads tem de
   ser a mesma. Isso já vale para o `op()` atual, conferido com D = 3 a 6,
   tau = 1 e 3, em 10⁵ pontos.
3. **Contra o `op_ind()`.** O `op_ind(op(x, D), D)` atual tem de ser igual ao
   índice novo mais 1, porque os dois seguem a ordem do `op_empty()`.
4. **Com empates.** A referência usa `rnorm`, que quase nunca repete valores.
   Faltam séries com empates, por exemplo `round(rnorm(n), 1)` e séries de
   inteiros, para confirmar que a inserção estável desempata como o `orderp_c`
   (quem aparece antes na janela vem primeiro).
5. **Com `NA` e `NaN`.** Toda comparação com `NaN` dá falso, então o resultado
   atual depende da ordem em que o `orderp_c` compara. Vale decidir o
   comportamento desejado (erro, ou ignorar a janela) em vez de reproduzir o
   atual.

Depois, rodar de novo o `bench/bench-openmp.R` e comparar com
`bench/resultados/openmp.csv`.

### Limites

- **8 núcleos físicos.** Na máquina medida o ganho continua parando em 8
  threads; as melhorias reduzem o tempo, mas não mudam isso.
- **D ≥ 10.** Os nomes atuais ficam ambíguos (`1` seguido de `10` vira `110`),
  e a ordem dos textos deixa de ser a ordem das permutações. Esse limite já
  existe hoje; com o índice inteiro, D = 10 a 12 passaria a funcionar
  internamente (13! já não cabe num `int`).
- **Séries com mais de 2³¹ − 1 pontos.** O código usa `int` para n e para a
  posição da janela. Trocar por `R_xlen_t` permite vetores longos do R.

### Ganho esperado

Pela decomposição medida, com 8 threads e 10⁸ pontos, D = 3:

| Função | Hoje | Esperado | De onde vem |
|---|---|---|---|
| `op_pd()` | 12,0 s | ~1 s ou menos | Some a parte serial de 10,6 s; o cálculo paralelo de 1,3 s fica menor com o item 1 |
| `op()` | 4,5 s | ~1 s | A cópia some; a conversão para texto vira cópia de ponteiros, ainda serial |

São estimativas a partir da medição, não tempos medidos: as mudanças ainda não
foram implementadas.
