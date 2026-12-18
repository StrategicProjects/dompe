#!/bin/sh
# Copia o contrato (spec/api.json), o catálogo de entidades e as amostras para dentro
# de cada pacote. Rode depois de mudar qualquer coisa em spec/.
set -eu
raiz=$(cd "$(dirname "$0")/.." && pwd)
cp "$raiz/spec/api.json" "$raiz/python/src/dompe/api.json"
cp "$raiz/spec/entidades_amupe.tsv" "$raiz/python/src/dompe/entidades_amupe.tsv"
mkdir -p "$raiz/r/inst" "$raiz/r/tests/testthat/fixtures" "$raiz/python/tests/fixtures"
cp "$raiz/spec/api.json" "$raiz/r/inst/api.json"
cp "$raiz/spec/entidades_amupe.tsv" "$raiz/r/inst/entidades_amupe.tsv"
cp "$raiz"/spec/fixtures/* "$raiz/python/tests/fixtures/"
cp "$raiz"/spec/fixtures/* "$raiz/r/tests/testthat/fixtures/"
echo "contrato, catálogo e amostras copiados para python/ e r/"
