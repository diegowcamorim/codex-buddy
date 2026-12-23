<p align="center"><img width="128" alt="Ícone do Codex Buddy" src="docs/icon.png" /></p>

# Codex Buddy

[Read in English](README.en.md)

O Codex Buddy é um app pequeno para Mac que mostra o que o Codex está fazendo. Ele fica na Touch Bar ou no topo da tela. O logo do Codex, a nuvem com o `>_`, muda conforme o estado: flutua com o cursor piscando enquanto o Codex espera você, incha um lóbulo de cada vez enquanto trabalha, salta e balança quando precisa da sua permissão, e troca o `>_` por um `✓` quando termina. O app também deixa os comandos de barra do Codex a um toque e mostra o uso do seu plano.

É gratuito e de código aberto (MIT), e funciona só no Mac. Começou como um fork do [Claude Buddy](https://github.com/SyedAliAsghar-512/claude-buddy) (veja os [créditos](#créditos)) e é irmão do [Kimi Buddy](https://github.com/diegowcamorim/kimi-buddy).

<img width="600" alt="A barra do Codex Buddy em cinco estados: Ready, trabalhando, Needs you, Done e Sleeping" src="docs/codex-buddy-bar.png" />

## Onde ele aparece

- Num MacBook Pro com Touch Bar (13", 15" e 16", de 2016 a 2022, incluindo os 13" com M1 e M2), ele fica na Touch Bar, com o logo na Control Strip. Se preferir ver na tela, abra o ícone na barra de menus e escolha *Show at top of screen instead*.
- Num MacBook com notch, ele fica em volta do notch.
- Em qualquer outro Mac, é uma pílula preta no topo da tela, no centro.

Fechada, a pílula mostra o logo e há quanto tempo o Codex está trabalhando (`!` quando o Codex precisa de você, `✓` quando termina). Passe o mouse ou clique para abrir as páginas. Ela abre sozinha quando o Codex pede permissão. Ela nunca pega o teclado, então os comandos continuam indo para a janela onde o Codex está rodando.

<img width="600" alt="A ilha fechada no topo da tela: o logo do Codex, o estado e o tempo de trabalho" src="docs/island-closed.png" />

<img width="600" alt="A ilha aberta, com fundo laranja: Needs you, Codex is asking for permission" src="docs/island-needs-you.png" />

## As páginas

São três, trocadas pelos botões à direita.

**Status.** O que o Codex está fazendo agora e há quanto tempo: rodando um comando, editando arquivos, procurando no código. Quando o turno termina com um git push, um commit ou testes passando, isso aparece no aviso de conclusão. Clique para voltar ao terminal ou editor da sessão. Segure (na Touch Bar) para ver o modelo e o esforço de raciocínio, o contexto, o uso do plano e o projeto e a branch.

<img width="600" alt="A página de status na ilha: Forging..., Running a command" src="docs/island-working.png" />

<img width="600" alt="A página de status na ilha depois de um push: Done!, Pushed, com o ✓ no logo" src="docs/island-done.png" />

**/ (comandos).** Os comandos de barra do Codex (`/compact`, `/new`, `/status`, `/usage`, `/model`, `/review`, `/diff`, `/resume`...) e os seus prompts em `~/.codex/prompts`, digitados como `/prompts:nome`. Toque num comando e ele é digitado na janela do Codex. Você mesmo aperta Return, a não ser que ligue *Run slash commands right away*. Branco é para os comandos nativos e azul para os seus prompts. As skills não entram na lista, porque no Codex elas são chamadas com `$nome`.

<img width="600" alt="A página de comandos na ilha: /compact, /new, /status, /usage, /model, /review" src="docs/island-commands.png" />

**Stats.** Seu plano, o uso de 5 horas e da semana com o horário em que cada um zera, o quanto o contexto está cheio e os tokens, prompts e sessões de hoje somando todas as sessões do Codex.

## Instalação

Você precisa do macOS 12 ou mais novo, das Xcode Command Line Tools (`xcode-select --install`) e do Codex, instalado e aberto pelo menos uma vez.

```bash
git clone https://github.com/diegowcamorim/codex-buddy.git
cd codex-buddy
./install.sh --login
```

Isso compila o app no seu Mac, copia para `/Applications`, coloca o script de hook em `~/.codex-buddy` e adiciona os hooks ao `~/.codex/hooks.json` (ou ao `hooks.json` do `CODEX_HOME`, se você usa essa variável). Uma cópia de segurança fica ao lado, como `hooks.json.codex-buddy-backup`. O `--login` faz o Codex Buddy abrir junto com o login; sem ele, você abre o app quando quiser.

Falta um passo, que só você pode dar: abra o Codex, digite `/hooks` e aprove os hooks novos. O Codex não roda um hook que você ainda não aprovou, e até lá o Codex Buddy fica parado em *Ready*.

Na primeira vez que você toca num comando, o macOS pede para deixar o Codex Buddy controlar o computador, porque é assim que ele digita o comando. Ative em Ajustes do Sistema → Privacidade e Segurança → Acessibilidade e toque de novo. Se você tem um certificado Apple Development, o app é assinado com ele e o macOS lembra a permissão nas atualizações. Sem certificado, rode `./make-signing-cert.sh` uma vez antes do `./install.sh`.

## Barra de menus

O ícone na barra de menus tem os ajustes: mostrar ou esconder, Touch Bar ou topo da tela, *Keep showing*, *Pop up when status changes*, *Run slash commands right away*, *Only while Codex is running*, sons para quando o Codex precisa de você ou termina, uma prévia de cada animação e as atualizações.

Com *Only while Codex is running* ligado (o padrão), o Codex Buddy aparece quando você abre o `codex` e some alguns segundos depois que ele fecha. Enquanto isso, quase não usa CPU. O `codex app-server` que o app ChatGPT deixa rodando o tempo todo não conta.

## Atualização

O Codex Buddy confere o GitHub uma vez por dia. Quando há versão nova, aparece um ponto no ícone da barra de menus e o menu oferece *Update Codex Buddy…*. Ele pergunta antes, roda `git pull` e `./install.sh` e reinicia. Para atualizar à mão: `cd codex-buddy && git pull && ./install.sh --login`.

## Privacidade e rede

- Os hooks gravam o que cada sessão está fazendo em `~/.codex-buddy`. Nada dali sai do seu Mac.
- O modelo, o contexto, o uso do plano e os números de hoje vêm dos arquivos de sessão que o próprio Codex grava em `~/.codex/sessions`. O app só lê esses arquivos. Ele não chama a API da OpenAI e não toca no seu login.
- Uma vez por dia ele roda `git fetch` para ver se há atualização. É a única vez que ele usa a rede, e dá para desligar no menu.

## Desinstalar

```bash
./install.sh --uninstall
```

Isso remove o app, os hooks do `hooks.json` (os seus outros hooks ficam), o item de login e a pasta `~/.codex-buddy`.

## Limites conhecidos

- A Touch Bar e o topo da tela comportam um app por vez. Se você também usa o Claude Buddy ou o Kimi Buddy, deixe só um deles rodando.
- Não há botões de Sim / Não para os pedidos de permissão, como no Claude Buddy. Eles apertariam Return ou Esc por você, e isso ainda não foi testado nos pedidos do Codex.
- O uso do plano aparece depois da primeira resposta do Codex numa sessão recente. O Codex grava esses números junto com cada resposta e comprime os arquivos de sessão antigos, que o app não lê.
- As janelas de uso aparecem como *5 HOURS* e *WEEK*. Se o seu plano tiver janelas de outro tamanho, a mais curta que um dia entra na primeira e a outra na segunda.
- Foi feito e testado com o Codex CLI no terminal. As sessões do Codex dentro do app ChatGPT não foram testadas.

## Como funciona

| Onde | O que tem |
|---|---|
| `hooks/codex-buddy-hook.sh` | Roda a cada evento do Codex e grava o estado da sessão em `~/.codex-buddy` |
| `Sources/main.swift` | A Touch Bar, as páginas e o menu |
| `Sources/Island.swift` | O topo da tela |
| `Sources/Logo.swift` | O logo do Codex e as animações, desenhados em código |
| `Sources/Stats.swift`, `Details.swift` | O uso do plano, os números de hoje e os detalhes da sessão, lidos dos arquivos do Codex |
| `Sources/Commands.swift`, `Presence.swift`, `Updater.swift` | Comandos de barra, detecção do Codex, atualizações |
| `install.sh`, `build.sh`, `tests/check.sh` | Instalação, compilação e um teste do hook, do instalador e dos parsers (`sh tests/check.sh` depois de compilar) |

## Créditos

O Codex Buddy é um fork do [Claude Buddy](https://github.com/SyedAliAsghar-512/claude-buddy), de [@SyedAliAsghar-512](https://github.com/SyedAliAsghar-512), que por sua vez nasceu do [Touchbar Claude](https://github.com/nokzon/touchbar-claude), de [Janelle Tan](https://github.com/nokzon). O código da Touch Bar e da ilha, as páginas e o acompanhamento das sessões vêm desses projetos. Esta versão fica só com o Codex e troca o mascote do Claude pelo logo do Codex.

O Codex Buddy é um projeto independente, sem ligação com a OpenAI ou com a Anthropic. Codex e o logo do Codex pertencem à OpenAI. O logo é redesenhado em código só para mostrar o estado do Codex.

## Licença

[MIT](LICENSE). Se você compartilhar ou construir em cima deste projeto, mantenha os avisos de copyright e o link para os projetos acima.
