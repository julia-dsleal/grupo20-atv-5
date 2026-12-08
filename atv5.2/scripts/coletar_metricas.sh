#!/bin/bash
# Coleta métricas de pods e HPA/VPA a cada 10 segundos
# Uso: ./coletar_metricas.sh <duracao_segundos> <arquivo_saida>
# Exemplo: ./coletar_metricas.sh 120 resultados/hpa-cpu-teste1.txt

DURACAO=${1:-120}
SAIDA=${2:-metricas.txt}
INTERVALO=10

echo "Coletando métricas por ${DURACAO}s → $SAIDA"
echo "" > "$SAIDA"

INICIO=$(date +%s)
while true; do
  AGORA=$(date +%s)
  ELAPSED=$((AGORA - INICIO))
  if [ $ELAPSED -ge $DURACAO ]; then
    break
  fi

  echo "=== t=${ELAPSED}s ===" >> "$SAIDA"
  echo "--- Pods ---" >> "$SAIDA"
  kubectl top pods 2>/dev/null >> "$SAIDA"
  echo "--- HPA ---" >> "$SAIDA"
  kubectl get hpa 2>/dev/null >> "$SAIDA"
  echo "--- VPA ---" >> "$SAIDA"
  kubectl get vpa 2>/dev/null >> "$SAIDA"
  echo "--- Replicas ---" >> "$SAIDA"
  kubectl get pods -o wide 2>/dev/null >> "$SAIDA"
  echo "" >> "$SAIDA"

  sleep $INTERVALO
done

echo "Métricas salvas em $SAIDA"
