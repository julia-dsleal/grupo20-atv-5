#!/bin/bash
# Teste de carga para as 3 apps
# Uso: ./teste_carga.sh <app> <duracao_segundos> <concorrencia>
# Exemplo: ./teste_carga.sh cpu 60 10

APP=$1
DURACAO=${2:-60}
CONCORRENCIA=${3:-10}

MINIKUBE_IP=$(minikube ip)

case $APP in
  cpu)
    URL="http://$MINIKUBE_IP:30001/cpu?n=50000"
    ;;
  mem)
    URL="http://$MINIKUBE_IP:30002/mem?mb=64"
    ;;
  io)
    URL="http://$MINIKUBE_IP:30003/io?kb=1024"
    ;;
  *)
    echo "Uso: $0 <cpu|mem|io> [duracao] [concorrencia]"
    exit 1
    ;;
esac

echo "=== Teste de carga: $APP ==="
echo "URL: $URL"
echo "Duração: ${DURACAO}s | Concorrência: $CONCORRENCIA"
echo ""

# Instalar hey se necessário
if ! command -v hey &> /dev/null; then
  echo "Instalando hey..."
  wget -qO /tmp/hey https://hey-release.s3.us-east-2.amazonaws.com/hey_linux_amd64
  chmod +x /tmp/hey
  sudo mv /tmp/hey /usr/local/bin/hey
fi

hey -z "${DURACAO}s" -c "$CONCORRENCIA" "$URL"
