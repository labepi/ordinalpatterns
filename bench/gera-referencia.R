# gera-referencia.R — saídas de referência da versão OpenMP (1 thread), para
# conferir que outras implementações (CUDA) dão exatamente o mesmo resultado.
#
# Uso, da raiz do repositório, com o pacote instalado:
#   Rscript bench/gera-referencia.R [arquivo de saída]
#
# Padrão: bench/resultados/referencia-openmp.rds (~9 MB, fora do git: é
# determinístico, regenerar a partir da semente fixa).
#
# Conteúdo: as séries usadas (x_1e5, x_1e6, rnorm com semente 2026) e, para
# D = 3..6 e tau = 1, 3, a saída de op() sobre x_1e5 e de op_pd() sobre x_1e6.
suppressMessages(library(ordinalpatterns))

args <- commandArgs(trailingOnly = TRUE)
saida <- if (length(args)) args[1] else "bench/resultados/referencia-openmp.rds"

set.seed(2026)
x5 <- rnorm(1e5); x6 <- rnorm(1e6)
ref <- list(x_1e5 = x5, x_1e6 = x6, op = list(), op_pd = list())
for (D in 3:6) for (tau in c(1, 3)) {
  k <- sprintf("D%d_tau%d", D, tau)
  ref$op[[k]]    <- op(x5, D, tau, threads = 1)
  ref$op_pd[[k]] <- op_pd(x6, D, tau, threads = 1)
}
dir.create(dirname(saida), showWarnings = FALSE, recursive = TRUE)
saveRDS(ref, saida)
cat("referência salva em", saida, "\n")
