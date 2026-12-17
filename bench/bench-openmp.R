# bench-openmp.R — tempo de op() e op_pd() da versão OpenMP.
#
# Uso, da raiz do repositório, com o pacote instalado:
#   Rscript bench/bench-openmp.R            # n = 1e6, 1e7, 1e8 (~12 min)
#   Rscript bench/bench-openmp.R --rapido   # só n = 1e6 (segundos)
#
# Para cada n, D = 3 e 6 (tau = 1) e threads = 1, 2, 4, 8, 16, grava a mediana
# do tempo decorrido de 7 (1e6), 3 (1e7) ou 2 (1e8) repetições, com gc() antes
# de cada uma. Saída: bench/resultados/openmp.csv (ou openmp-rapido.csv).
suppressMessages(library(ordinalpatterns))

rapido <- "--rapido" %in% commandArgs(trailingOnly = TRUE)
tamanhos <- if (rapido) 1e6 else c(1e6, 1e7, 1e8)
reps <- c(7, 3, 2); names(reps) <- c(1e6, 1e7, 1e8)
saida <- file.path("bench/resultados", if (rapido) "openmp-rapido.csv" else "openmp.csv")

res <- data.frame()
for (n in tamanhos) {
  set.seed(1); x <- rnorm(n)
  for (D in c(3, 6)) for (t in c(1, 2, 4, 8, 16)) for (f in c("op", "op_pd")) {
    fn <- get(f)
    tempos <- replicate(reps[[as.character(n)]], {
      invisible(gc()); system.time(fn(x, D, 1, threads = t))[["elapsed"]]
    })
    res <- rbind(res, data.frame(funcao = f, n = n, D = D, threads = t,
                                 seg = median(tempos)))
    cat(sprintf("%-5s n=%.0e D=%d threads=%2d  %.3fs\n", f, n, D, t, median(tempos)))
  }
  rm(x); invisible(gc())
}
dir.create(dirname(saida), showWarnings = FALSE, recursive = TRUE)
write.csv(res, saida, row.names = FALSE)
cat("resultados em", saida, "\n")
