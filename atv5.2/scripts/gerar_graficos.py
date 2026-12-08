#!/usr/bin/env python3
"""Gera gráficos dos resultados dos testes HPA a partir dos arquivos de métricas."""

import re
import os
import matplotlib.pyplot as plt
import matplotlib
matplotlib.use('Agg')

DIR_RESULTADOS = os.path.join(os.path.dirname(__file__), '..', 'resultados')
DIR_GRAFICOS = os.path.join(DIR_RESULTADOS, 'graficos')
os.makedirs(DIR_GRAFICOS, exist_ok=True)

TESTES = [
    ('cpu', 'cpu', 'CPU-bound — HPA por CPU'),
    ('cpu', 'memory', 'CPU-bound — HPA por Memória'),
    ('mem', 'cpu', 'Memory-bound — HPA por CPU'),
    ('mem', 'memory', 'Memory-bound — HPA por Memória'),
    ('io', 'cpu', 'IO-bound — HPA por CPU'),
    ('io', 'memory', 'IO-bound — HPA por Memória'),
]


def parse_metricas(filepath):
    """Extrai séries temporais de uso e réplicas do arquivo de métricas."""
    tempos = []
    usos = []
    replicas = []

    with open(filepath) as f:
        for line in f:
            m = re.search(
                r'hpa-\w+\s+Deployment/\w+-app\s+'
                r'(?:cpu|memory):\s+(?:(\d+)%|<unknown>)/\d+%\s+'
                r'\d+\s+\d+\s+(\d+)\s+(\S+)',
                line
            )
            if m:
                uso_val = int(m.group(1)) if m.group(1) else None
                rep = int(m.group(2))
                age_str = m.group(3)
                secs = age_to_seconds(age_str)
                if secs is not None:
                    tempos.append(secs)
                    usos.append(uso_val)
                    replicas.append(rep)

    return tempos, usos, replicas


def age_to_seconds(age_str):
    """Converte string de idade K8s (ex: '2m35s', '61s', '14m') para segundos."""
    total = 0
    m = re.match(r'(?:(\d+)m)?(\d+)?s?$', age_str)
    if m:
        if m.group(1):
            total += int(m.group(1)) * 60
        if m.group(2):
            total += int(m.group(2))
        return total
    m = re.match(r'(\d+)m$', age_str)
    if m:
        return int(m.group(1)) * 60
    return None


def plot_teste(app, politica, titulo):
    arquivo = os.path.join(DIR_RESULTADOS, f'hpa-{app}-por-{politica}-metricas.txt')
    if not os.path.exists(arquivo):
        print(f'  SKIP {arquivo} (não encontrado)')
        return

    tempos, usos, replicas = parse_metricas(arquivo)
    if not tempos:
        print(f'  SKIP {titulo} (sem dados)')
        return

    t_min = [t / 60 for t in tempos]

    fig, ax1 = plt.subplots(figsize=(10, 5))

    color_uso = '#e74c3c'
    color_rep = '#3498db'

    ax1.set_xlabel('Tempo (min)')
    label_uso = 'Uso de CPU (%)' if politica == 'cpu' else 'Uso de Memória (%)'
    ax1.set_ylabel(label_uso, color=color_uso)

    usos_plot = [u if u is not None else 0 for u in usos]
    ax1.plot(t_min, usos_plot, color=color_uso, linewidth=2, label=label_uso)

    limiar = 50 if politica == 'cpu' else 70
    ax1.axhline(y=limiar, color=color_uso, linestyle='--', alpha=0.5,
                label=f'Limiar ({limiar}%)')
    ax1.tick_params(axis='y', labelcolor=color_uso)

    ax2 = ax1.twinx()
    ax2.set_ylabel('Réplicas', color=color_rep)
    ax2.step(t_min, replicas, color=color_rep, linewidth=2, where='post',
             label='Réplicas')
    ax2.set_ylim(0, 6)
    ax2.set_yticks(range(0, 7))
    ax2.tick_params(axis='y', labelcolor=color_rep)

    ax1.axvspan(0, 1, alpha=0.05, color='gray', label='Estabilização')
    ax1.axvspan(1, 4, alpha=0.1, color='orange', label='Carga (180s)')

    lines1, labels1 = ax1.get_legend_handles_labels()
    lines2, labels2 = ax2.get_legend_handles_labels()
    ax1.legend(lines1 + lines2, labels1 + labels2, fontsize=8,
               framealpha=0.95, loc='upper center', ncol=5,
               bbox_to_anchor=(0.5, -0.12))

    plt.title(titulo, fontsize=13, fontweight='bold')
    fig.tight_layout()

    nome = f'hpa-{app}-por-{politica}.png'
    caminho = os.path.join(DIR_GRAFICOS, nome)
    fig.savefig(caminho, dpi=150)
    plt.close(fig)
    print(f'  OK {caminho}')


def plot_comparativo():
    """Gera gráfico comparativo de todas as apps."""
    fig, axes = plt.subplots(2, 3, figsize=(16, 10))

    for idx, (app, politica, titulo) in enumerate(TESTES):
        row, col = divmod(idx, 3)
        ax = axes[row][col]

        arquivo = os.path.join(DIR_RESULTADOS, f'hpa-{app}-por-{politica}-metricas.txt')
        if not os.path.exists(arquivo):
            ax.text(0.5, 0.5, 'Sem dados', ha='center', va='center')
            ax.set_title(titulo, fontsize=10)
            continue

        tempos, usos, replicas = parse_metricas(arquivo)
        if not tempos:
            ax.text(0.5, 0.5, 'Sem dados', ha='center', va='center')
            ax.set_title(titulo, fontsize=10)
            continue

        t_min = [t / 60 for t in tempos]
        usos_plot = [u if u is not None else 0 for u in usos]

        ax.plot(t_min, usos_plot, color='#e74c3c', linewidth=1.5, label='Uso (%)')
        limiar = 50 if politica == 'cpu' else 70
        ax.axhline(y=limiar, color='#e74c3c', linestyle='--', alpha=0.4)
        ax.tick_params(axis='y')

        ax2 = ax.twinx()
        ax2.step(t_min, replicas, color='#3498db', linewidth=1.5, where='post',
                 label='Réplicas')
        ax2.set_ylim(0, 6)
        ax2.set_yticks([1, 3, 5])
        ax2.tick_params(axis='y')

        ax.set_title(titulo, fontsize=10, fontweight='bold')
        if row == 1:
            ax.set_xlabel('Tempo (min)')

    from matplotlib.lines import Line2D
    from matplotlib.patches import Patch
    legend_elements = [
        Line2D([0], [0], color='#e74c3c', lw=1.5, label='Uso (%)'),
        Line2D([0], [0], color='#e74c3c', lw=1, ls='--', alpha=0.5, label='Limiar'),
        Line2D([0], [0], color='#3498db', lw=1.5, label='Réplicas'),
    ]
    fig.legend(handles=legend_elements, loc='lower center', ncol=3, fontsize=10,
               framealpha=0.95)

    fig.suptitle('Resultados HPA — Todos os Cenários', fontsize=14, fontweight='bold')
    fig.tight_layout(rect=[0, 0.05, 1, 1])
    caminho = os.path.join(DIR_GRAFICOS, 'hpa-comparativo.png')
    fig.savefig(caminho, dpi=150)
    plt.close(fig)
    print(f'  OK {caminho}')


if __name__ == '__main__':
    print('Gerando gráficos individuais...')
    for app, politica, titulo in TESTES:
        plot_teste(app, politica, titulo)

    print('Gerando gráfico comparativo...')
    plot_comparativo()

    print('Pronto!')
