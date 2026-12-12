# NF Browser — Developer & Claude Guide

## Quick Update & Launch Workflow

Após cada alteração de código, para compilar, instalar e reiniciar o navegador automaticamente:

```bash
./scripts/install.sh --launch
```

Este script:
1. Executa `setup-cef.sh` e `xcodegen` (se necessário).
2. Compila a aplicação em modo Debug sem necessidade de assinatura de desenvolvedor paga (`CODE_SIGN_IDENTITY="" CODE_SIGNING_REQUIRED=NO`).
3. Copia o bundle para `/Applications/NFBrowser.app`.
4. Aplica assinatura ad-hoc com entitlements de debug (`NFBrowser-debug.entitlements`).
5. Finaliza instâncias anteriores e abre a nova versão (`open /Applications/NFBrowser.app`).

---

## Build & Test Commands

- **Build de depuração (sem instalar):**
  ```bash
  ./scripts/xcbuild-debug.sh
  ```
- **Formatação de código:**
  ```bash
  swiftformat . --quiet
  ```
- **Linter:**
  ```bash
  swiftlint lint --fix
  ```
- **Executar testes unitários:**
  ```bash
  TEST_RUNNER_CFFIXED_USER_HOME=$(mktemp -d) xcodebuild test -scheme NFBrowser -destination "platform=macOS" -only-testing:NFBrowserTests
  ```
- **Regenerar projeto Xcode após alterar `project.yml`:**
  ```bash
  xcodegen
  ```

---

## Architecture Overview

- **Stack**: macOS 15+, SwiftUI, AppKit, SwiftData, WebKit e CEF (Chromium).
- **Features/Sidebar**:
  - `ContainerView.swift`: Visão do container/espaço ativo.
  - `TabList/FavTabsList.swift`: Grade de favoritos (`FavTabsGrid`), até 4 itens por linha.
  - `TabList/PinnedTabsList.swift`: Lista de abas fixadas.
  - `TabList/NormalTabsList.swift`: Lista de abas abertas.
  - `SidebarView.swift`: Estrutura principal da barra lateral.
- **Features/Tabs**: Modelos de aba (`Tab.swift`, `TabContainer.swift`), gerenciamento (`TabManager.swift`) e drag & drop (`SectionDropDelegate.swift`, `TabDropDelegate.swift`).
- **Features/Browser**: Conteúdo da página, split view e barra de endereço (`URLBar`).
- **Vendor/CEF**: Binários e wrappers do Chromium Embedded Framework gerenciados via `scripts/setup-cef.sh`.
