#!/bin/bash
# instala-r.sh — R 4.6 do CRAN + pacotes binários do r2u (Ubuntu 24.04 "noble").
# Rodar com: sudo bash scripts/instala-r.sh
set -euo pipefail

[[ $EUID -eq 0 ]] || { echo "rode com sudo"; exit 1; }

apt-get update
apt-get install -y --no-install-recommends ca-certificates wget gnupg

# 1. Repositório do CRAN para Ubuntu (R 4.6.x; o do Ubuntu é 4.3.3)
wget -q -O /etc/apt/trusted.gpg.d/cran_ubuntu_key.asc \
    https://cloud.r-project.org/bin/linux/ubuntu/marutter_pubkey.asc
echo "deb [arch=amd64] https://cloud.r-project.org/bin/linux/ubuntu noble-cran40/" \
    > /etc/apt/sources.list.d/cran_r.list

# 2. r2u: pacotes do CRAN já compilados, via apt (evita compilar o igraph)
wget -q -O /etc/apt/trusted.gpg.d/cranapt_key.asc \
    https://eddelbuettel.github.io/r2u/assets/dirk_eddelbuettel_key.asc
echo "deb [arch=amd64] https://r2u.stat.illinois.edu/ubuntu noble main" \
    > /etc/apt/sources.list.d/cranapt.list

# Prioridade para o r2u sobre os r-cran-* do Ubuntu (o r-cran-rcpp de lá é
# 1.0.12, e o pacote exige >= 1.0.14)
cat > /etc/apt/preferences.d/99cranapt <<PIN
Package: *
Pin: release o=CRAN-Apt Project
Pin: release l=CRAN-Apt Packages
Pin-Priority: 700
PIN

apt-get update

# 3. R e ferramentas de compilação de pacotes
apt-get install -y --no-install-recommends r-base-core r-base-dev

# 4. Pacotes R do projeto e de desenvolvimento
apt-get install -y --no-install-recommends \
    r-cran-rcpp r-cran-igraph r-cran-roxygen2 r-cran-testthat r-cran-bench

echo
R --version | head -1
Rscript -e "for (p in c(\"Rcpp\",\"igraph\",\"roxygen2\",\"testthat\",\"bench\")) cat(p, as.character(packageVersion(p)), \"\n\")"
