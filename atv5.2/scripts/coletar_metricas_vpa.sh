#!/bin/bash
# Coleta métricas de pods e VPA a cada 10 segundos (versão VPA do coletar_metricas.sh)
# Uso: ./coletar_metricas_vpa.sh <duracao_segundos> <arquivo_saida>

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
  echo "--- VPA ---" >> "$SAIDA"
  kubectl get vpa -o custom-columns='NAME:.metadata.name,MODE:.spec.updatePolicy.updateMode,CPU_TARGET:.status.recommendation.containerRecommendations[0].target.cpu,MEM_TARGET:.status.recommendation.containerRecommendations[0].target.memory,CPU_UPPER:.status.recommendation.containerRecommendations[0].upperBound.cpu,MEM_UPPER:.status.recommendation.containerRecommendations[0].upperBound.memory' 2>/dev/null >> "$SAIDA"
  echo "--- Requests ---" >> "$SAIDA"
  kubectl get pods -o custom-columns='NAME:.metadata.name,CPU_REQ:.spec.containers[0].resources.requests.cpu,MEM_REQ:.spec.containers[0].resources.requests.memory,RESTARTS:.status.containerStatuses[0].restartCount,PHASE:.status.phase' 2>/dev/null >> "$SAIDA"
  echo "" >> "$SAIDA"

  sleep $INTERVALO
done

echo "Métricas salvas em $SAIDA"
