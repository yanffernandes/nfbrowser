# NFBrowser — guia de desenvolvimento

## Compilar e testar

O app requer macOS 15.4 ou posterior. O projeto usa o SDK do macOS 26. Consulte [CONTRIBUTING.md](CONTRIBUTING.md) para configurar o Xcode e conferir as versões das ferramentas.

```bash
./scripts/setup.sh
./scripts/check.sh
./scripts/test.sh
open NFBrowser.xcodeproj
```

- `./scripts/test.sh` compila o app e executa os testes em um perfil temporário.
- `./scripts/xcbuild-debug.sh` compila o app sem instalar.
- `./scripts/generate-project.sh` recria o projeto e copia as versões dos pacotes definidas no repositório.
- `./scripts/tool.sh swiftformat caminho/Arquivo.swift` formata um arquivo.

## Atualizar a instalação local

Para instalar o app, salve o trabalho e encerre o NFBrowser normalmente antes de executar `./scripts/install.sh --launch`. O instalador valida o novo pacote, guarda a versão anterior em `~/Library/Application Support/NFBrowser Backups/` e atualiza `/Applications/NFBrowser.app`.

## Architecture Overview

- **Stack**: macOS 15.4+, SwiftUI, AppKit, SwiftData, WebKit e CEF (Chromium).
- **Features/Sidebar**:
  - `ContainerView.swift`: Visão do container/espaço ativo.
  - `TabList/FavTabsList.swift`: Grade de favoritos (`FavTabsGrid`), com colunas ajustadas à largura disponível.
  - `TabList/PinnedTabsList.swift`: Lista de abas fixadas.
  - `TabList/NormalTabsList.swift`: Lista de abas abertas.
  - `SidebarView.swift`: Estrutura principal da barra lateral.
- **Features/Tabs**: Modelos de aba (`Tab.swift`, `TabContainer.swift`), gerenciamento (`TabManager.swift`) e drag & drop (`SectionDropDelegate.swift`, `TabDropDelegate.swift`).
- **Features/Browser**: Conteúdo da página, split view e barra de endereço (`URLBar`).
- **Vendor/CEF**: Binários e wrappers do Chromium Embedded Framework gerenciados via `scripts/setup-cef.sh`.
