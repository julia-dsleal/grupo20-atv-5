#!/bin/bash
# Roda todos os testes de HPA automaticamente
# Uso: ./executar_testes_hpa.sh

DURACAO=180
CONCORRENCIA=50
PAUSA_ESTABILIZAR=60
PAUSA_ESCALAR=300
DIR_RESULTADOS=~/atv5.2/resultados
DIR_HPA=~/atv5.2/hpa

mkdir -p "$DIR_RESULTADOS"

MINIKUBE_IP=$(minikube ip)

if ! command -v hey &> /dev/null; then
  echo "Instalando hey..."
  wget -qO /tmp/hey https://hey-release.s3.us-east-2.amazonaws.com/hey_linux_amd64
  chmod +x /tmp/hey
  sudo mv /tmp/hey /usr/local/bin/hey
fi

rodar_teste() {
  local APP=$1
  local POLITICA=$2
  local ARQUIVO_HPA=$3
  local PORTA=$4
  local ENDPOINT=$5
  local SAIDA="${DIR_RESULTADOS}/hpa-${APP}-por-${POLITICA}"

  echo ""
  echo "============================================"
  echo "  APP: $APP | POLÍTICA: $POLITICA"
  echo "============================================"

  echo "[1/6] Aplicando HPA..."
  kubectl apply -f "$ARQUIVO_HPA"

  echo "[2/6] Esperando ${PAUSA_ESTABILIZAR}s para estabilizar..."
  sleep $PAUSA_ESTABILIZAR

  echo "[3/6] Estado antes do teste:"
  kubectl get hpa
  kubectl top pods

  echo "[4/6] Iniciando coleta de métricas em background..."
  ~/atv5.2/scripts/coletar_metricas.sh $((DURACAO + PAUSA_ESCALAR)) "${SAIDA}-metricas.txt" &
  PID_METRICAS=$!

  echo "[5/6] Rodando teste de carga (${DURACAO}s, ${CONCORRENCIA} conexões)..."
  hey -z "${DURACAO}s" -c "$CONCORRENCIA" "http://${MINIKUBE_IP}:${PORTA}${ENDPOINT}" > "${SAIDA}-carga.txt" 2>&1
  cat "${SAIDA}-carga.txt"

  echo "[5.5/6] Esperando ${PAUSA_ESCALAR}s para observar escalonamento pós-carga..."
  sleep $PAUSA_ESCALAR

  echo "[6/6] Estado final:"
  kubectl get hpa >> "${SAIDA}-metricas.txt"
  kubectl top pods >> "${SAIDA}-metricas.txt"

  wait $PID_METRICAS 2>/dev/null

  echo "Removendo HPA..."
  kubectl delete -f "$ARQUIVO_HPA"
  sleep 10

  echo "Resultados salvos em ${SAIDA}-carga.txt e ${SAIDA}-metricas.txt"
  echo ""
}

echo "========================================"
echo "  TESTES DE HPA - INÍCIO"
echo "  $(date)"
echo "========================================"

# CPU-bound (n=500000: cálculo pesado de primos)
rodar_teste "cpu" "cpu"    "$DIR_HPA/cpu-hpa-cpu.yaml"    30001 "/cpu?n=500000"
rodar_teste "cpu" "memory" "$DIR_HPA/cpu-hpa-memory.yaml"  30001 "/cpu?n=500000"

# Memory-bound (mb=128, hold_ms=2000: aloca 256MB por 2s por requisição)
rodar_teste "mem" "cpu"    "$DIR_HPA/mem-hpa-cpu.yaml"    30002 "/mem?mb=128&hold_ms=2000"
rodar_teste "mem" "memory" "$DIR_HPA/mem-hpa-memory.yaml"  30002 "/mem?mb=128&hold_ms=2000"

# IO-bound (kb=10240: 10MB de escrita/leitura com fsync)
rodar_teste "io" "cpu"    "$DIR_HPA/io-hpa-cpu.yaml"    30003 "/io?kb=10240"
rodar_teste "io" "memory" "$DIR_HPA/io-hpa-memory.yaml"  30003 "/io?kb=10240"

echo "========================================"
echo "  TESTES DE HPA - FIM"
echo "  $(date)"
echo "========================================"
echo ""
echo "Todos os resultados estão em $DIR_RESULTADOS/"
ls -la "$DIR_RESULTADOS/"
