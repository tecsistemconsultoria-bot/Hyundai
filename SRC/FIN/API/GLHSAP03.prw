#Include 'Protheus.ch'

/***********************************************************************
Autor: Nicolas B Fernandes
Data: 03/12/2026
Uso: Glovis
Tipo: Job
Rotina: Financeiro
Função: GLHSAP03
Info: Lê a TOTVS_IF_RC_DOC_FOR_APPROVAL e grava os títulos a receber
      (SE1 - FINA040) e a pagar (SE2 - FINA050).
      Cada título gera um log na ZZL (evento 02 - Criar Receber ou
      03 - Criar Pagar).
Parâmetros (SX6, tipo Caractere):
      MV_XAPRTAB - tabela de leitura (opcional; padrão
                   PROTHEUS_SAP_EAI.dbo.TOTVS_IF_RC_DOC_FOR_APPROVAL)
      MV_XAPRNTR - natureza dos títulos a receber (SE1) - obrigatório
      MV_XAPRNTP - natureza dos títulos a pagar (SE2) - obrigatório
      MV_XAPRBCO - banco dos títulos de adiantamento (RA e PA)
      MV_XAPRAGE - agência desse banco
      MV_XAPRCTA - conta desse banco
                   (os três de banco são obrigatórios só para RA/PA
                   e precisam existir juntos na SA6)
      MV_XAPRLOT - lote dos lançamentos contábeis (CT2) dos
                   documentos SA (opcional; padrão SAP001)
16/12/2026: documentos SAP do tipo SA (BLART) que não têm linha de
      cliente nem de fornecedor (nenhuma linha KOART D ou K) viram um
      lançamento contábil na CT2 (CTBA102), com log na ZZL
      (evento 10 - Lanc. Contabil SAP).
17/12/2026: documentos SAP do tipo ZP (pagamento) também viram
      lançamento contábil na CT2, mesmo tendo linha de fornecedor
      (KOART K). Todas as linhas do IFNUM entram em sequência no mesmo
      lançamento. O IFNUM é gravado no CT2_ZZIFNU e o item (IFITM)
      no CT2_ZZIFTM.
      Os títulos (SE1/SE2) gravam o IFNUM no E1_ZZIFNU / E2_ZZIFNU,
      para conferir depois na DOC MAP se o título foi contabilizado.
18/12/2026: MUDANÇA DE REGRA - todos os documentos do SAP vão para a
      CT2 (qualquer BLART: DR, KR, ZR, BF, DZ, KZ, SA, ZP...). O job não
      cria mais títulos (SE1/SE2); as funções de título ficaram no
      fonte, mas não são mais chamadas.
      Cada lançamento gravado é registrado na
      TOTVS_IF_RC_DOC_MAPPING (Key Map):
        SAP_KEY   = IFNUM do SAP
        TOTVS_KEY = 'TOT' + filial + data + lote + sublote + documento
                    do lançamento na CT2 (mesmo padrão do IFNUM da ZZJ)
        CT2_KEY   = CT2_KEY que veio na APPROVAL (se veio); senão vazio
        SENDYN    = ''
      Se o IFNUM já existir no Key Map, o lançamento é gravado normal
      (inclusive FT), mas o registro do Key Map NÃO é alterado: o log
      da ZZL avisa que ele já existia.
      Parâmetro novo (opcional): MV_XMAPTAB - tabela do Key Map
      (padrão PROTHEUS_SAP_EAI.dbo.TOTVS_IF_RC_DOC_MAPPING)
22/12/2026: conferência do Key Map (ConfMapa) no fim de cada execução:
      todo documento do SAP que está na CT2 e não está na DOC_MAPPING
      é registrado nela. O lançamento passa a ser localizado na CT2
      pelo IFNUM (CT2_ZZIFNU), e não mais pelo histórico.
************************************************************************/

/*
+-------------------        GLHSAP03      -------------------------+
| Gravacao generica de titulos a receber (SE1) e a pagar (SE2).     |
|                                                                    |
| Como funciona:                                                     |
|  - GrvTitRec() grava um titulo a receber pela rotina padrao       |
|    FINA040 (MsExecAuto).                                           |
|  - GrvTitPag() grava um titulo a pagar pela rotina padrao         |
|    FINA050 (MsExecAuto).                                           |
|  - As duas recebem os dados num array simples, conferem se o      |
|    cliente/fornecedor e a natureza existem, e devolvem o erro     |
|    em texto quando a gravacao falha.                               |
|  - Nao tem nada fixo de cliente: usa so campos padrao TOTVS,      |
|    entao funciona em qualquer base Protheus.                       |
|                                                                    |
| Rotinas:                                                           |
|  - U_GLHSAP03 : job que le a TOTVS_IF_RC_DOC_FOR_APPROVAL e grava |
|                 os titulos (PREPARADO, ainda nao testado).        |
|  - U_JGLHSAP03 : grava DADOS DE TESTE (rodar pelo menu/formulas).  |
|                                                                    |
| Parametros (SX6) do job - se nao existirem, usa o valor padrao:   |
|  MV_XAPRTAB - tabela de leitura                                    |
|  MV_XAPRNTR - natureza dos titulos a receber (sem padrao)          |
|  MV_XAPRNTP - natureza dos titulos a pagar   (sem padrao)          |
|  MV_XAPRBCO / MV_XAPRAGE / MV_XAPRCTA - banco, agencia e conta     |
|               usados nos titulos RA (receber) e PA (pagar)         |
|                                                                    |
| Controle do que ja foi lido (coluna STATUS da tabela):            |
|  vazio = pendente | 'S' = titulo gravado | 'E' = erro              |
|  'D' = duplicado (o SAP reenviou um documento já importado)        |
|  Para reprocessar uma linha com erro, volte o STATUS para vazio.  |
|                                                                    |
| Chave do titulo:                                                   |
|  1) Linha com CT2_KEY (documento que saiu do TOTVS): a chave vem   |
|     do CT2_KEY, no formato                                         |
|     REC: E1_FILIAL+E1_CLIENTE+E1_LOJA+E1_PREFIXO+E1_NUM+E1_PARCELA+|
|          E1_TIPO                                                   |
|     PAY: E2_FILIAL+E2_PREFIXO+E2_NUM+E2_PARCELA+E2_TIPO+E2_FORNECE+|
|          E2_LOJA                                                   |
|  2) Linha sem CT2_KEY (documento que nasceu no SAP, IFNUM SAP...): |
|     - REC/PAY pelo KOART: D = cliente (REC), K = fornecedor (PAY)  |
|     - só a fatura vira título: D com DC 1 / K com DC 2             |
|       (D com DC 2 e K com DC 1 são recebimento/pagamento: a baixa  |
|       vem depois pela CLEAR_DOC)                                   |
|     - cliente/fornecedor: CODCLI+ZZLOJC / CODFOR+ZZLOJF            |
|     - prefixo MV_XAPRPRF (padrão SAP), tipo MV_XAPRTIP (padrão NF) |
|     - número: 9 últimos dígitos do BELNR; parcela: o IFITM         |
|     SUPOSIÇÃO (09/12): ainda não confirmado com a Glovis.          |
|                                                                    |
| Lançamento contábil (16/12) - documento SA sem cliente/fornecedor:|
|  - entra o documento inteiro (todas as linhas do IFNUM), porque o |
|    débito tem que fechar com o crédito                             |
|  - BLART = SA, sem CT2_KEY e sem nenhuma linha KOART D ou K       |
|  - BLART = ZP (pagamento, 17/12), sem CT2_KEY: entra mesmo com    |
|    linha KOART K (débito no fornecedor x crédito no banco)        |
|  - CT2_ZZIFNU = IFNUM do documento SAP                             |
|  - CT2_ZZIFTM = IFITM (item do documento SAP) de cada linha         |
|  - DC 1: conta da coluna DEBITO / DC 2: conta da coluna CREDIT    |
|    (já vêm convertidas para o plano de contas do Protheus)        |
|  - centro de custo: coluna CCUSTO (se vier preenchida)            |
|  - data: BUDAT / lote: MV_XAPRLOT / sublote: 001                  |
|  - documento: a CTBA102 dá o próximo número livre do lote       |
|  - todas as linhas do IFNUM ficam com STATUS S (gravou) ou E      |
|  - ativo imobilizado (KOART A) ainda fica de fora                 |
|                                                                    |
| Reenvio do SAP (17/12): o SAP pode mandar o mesmo documento de    |
| novo com outro IFNUM (ex.: SAPBR1020260018... e depois             |
| SAPBR1020261218...). Antes de importar, o job procura o mesmo     |
| BELNR + GJAHR com STATUS S em outro IFNUM. Se achar, não importa  |
| de novo: marca STATUS D (duplicado) e grava o log com o IFNUM que |
| já foi importado.                                                  |
+--------------------------------------------------------------------+
*/

#Define TAB_APR "PROTHEUS_SAP_EAI.dbo.TOTVS_IF_RC_DOC_FOR_APPROVAL"
#Define TAB_MAP "PROTHEUS_SAP_EAI.dbo.TOTVS_IF_RC_DOC_MAPPING"

User Function JGLHSAP03()

	Local aRec  := {}
	Local aPag  := {}
	Local cErro := ""
	Local cMsg  := ""
	Local lAbriuAmb := .F.

	// Rodando direto pelo SmartClient (sem entrar no Protheus) o
	// ambiente nao esta aberto: abre na empresa 01 / filial 01
	If Select("SX2") == 0
		RpcSetType(3)
		RpcSetEnv("01", "01")
		lAbriuAmb := .T.
	EndIf

	// ----------------------------------------------------------------
	// DADOS DE TESTE - codigos que existem na base protheus_sap
	// ----------------------------------------------------------------
	aRec := { ;
		{"E1_PREFIXO", "TST"                }, ;
		{"E1_NUM"    , "000000001"          }, ;
		{"E1_PARCELA", " "                  }, ;
		{"E1_TIPO"   , "DP"                 }, ;
		{"E1_NATUREZ", "IRF"                }, ;
		{"E1_CLIENTE", "000001"             }, ;
		{"E1_LOJA"   , "01"                 }, ;
		{"E1_EMISSAO", dDataBase            }, ;
		{"E1_VENCTO" , dDataBase + 30       }, ;
		{"E1_VALOR"  , 100.00               }, ;
		{"E1_MOEDA"  , 1                    }, ;
		{"E1_HIST"   , "TESTE GLHSAP03J"     }  ;
	}

	aPag := { ;
		{"E2_PREFIXO", "TST"                }, ;
		{"E2_NUM"    , "000000001"          }, ;
		{"E2_PARCELA", " "                  }, ;
		{"E2_TIPO"   , "DP"                 }, ;
		{"E2_NATUREZ", "IRF"                }, ;
		{"E2_FORNECE", "000010"             }, ;
		{"E2_LOJA"   , "01"                 }, ;
		{"E2_EMISSAO", dDataBase            }, ;
		{"E2_VENCTO" , dDataBase + 30       }, ;
		{"E2_VALOR"  , 200.00               }, ;
		{"E2_MOEDA"  , 1                    }, ;
		{"E2_HIST"   , "TESTE GLHSAP03J"     }  ;
	}

	// ---------- Contas a receber ----------
	cErro := ""
	If GrvTitRec(aRec, @cErro)
		cMsg += "SE1 - titulo a receber gravado." + CRLF
	Else
		cMsg += "SE1 - ERRO: " + cErro + CRLF
	EndIf

	// ---------- Contas a pagar ----------
	cErro := ""
	If GrvTitPag(aPag, @cErro)
		cMsg += "SE2 - titulo a pagar gravado." + CRLF
	Else
		cMsg += "SE2 - ERRO: " + cErro + CRLF
	EndIf

	ConOut("[GLHSAP03J] " + StrTran(cMsg, CRLF, " | "))
	MsgInfo(cMsg, "GLHSAP03J")

	If lAbriuAmb
		RpcClearEnv()
	EndIf

Return

/*
GLHSAP03 - Job: le a tabela de APPROVAL e grava os titulos
Pode rodar pelo Schedule (empresa/filial chegam no aParam)
*/
User Function GLHSAP03(aParam)

	Local cEmpresa   := "01"     // Empresa (usado se nao vier do Schedule)
	Local cFilialEmp := "01"     // Filial  (usado se nao vier do Schedule)
	Local lAbriuAmb  := .F.
	Local nDocCtb    := 0     // documentos lidos para a CT2
	Local nOkCtb     := 0     // lançamentos gravados na CT2
	Local nErroCtb   := 0     // lançamentos com erro
	Local nZpCtb     := 0     // documentos ZP (pagamento) lidos para a CT2
	Local nZpOk      := 0     // documentos ZP gravados na CT2
	Local nDup       := 0     // documentos ignorados: já importados por outro IFNUM
	Local nMapOk     := 0     // lançamentos registrados no Key Map (DOC_MAPPING)
	Local nMapConf   := 0     // registrados no Key Map pela conferência (faltavam)
	Local nMapPend   := 0     // estão na CT2 e continuam sem registro no Key Map
	Local lJob       := .F.
	Local aPergs     := {}
	Local aRet       := {}
	Local aFiltro    := {"", "", "", CtoD(""), CtoD("")}   // BELNR, IFNUM, (sem uso), data de, data até (BUDAT) - vazio = todos

	// Quando roda pelo Schedule, empresa e filial chegam no aParam
	If ValType(aParam) == "A" .And. Len(aParam) >= 2
		cEmpresa   := aParam[1]
		cFilialEmp := aParam[2]
	EndIf

	// So abre o ambiente se ainda nao estiver aberto
	If Select("SX2") == 0
		RpcSetType(3)
		RpcSetEnv(cEmpresa, cFilialEmp)
		lAbriuAmb := .T.
	EndIf

	// Job = sem tela (Schedule): processa tudo. Pelo menu, abre a tela de filtros
	lJob := IsBlind()

	If !lJob
		// Filtros opcionais: em branco = todos
		aAdd(aPergs, {1, "Documento SAP (BELNR)", Space(10), "@!", "", "", "", 60 , .F.})
		aAdd(aPergs, {1, "IFNUM"                , Space(30), "@!", "", "", "", 120, .F.})
		aAdd(aPergs, {1, "Data lanc. SAP de"    , CtoD("") , ""  , "", "", "", 50 , .F.})
		aAdd(aPergs, {1, "Data lanc. SAP ate"   , CtoD("") , ""  , "", "", "", 50 , .F.})

		If !ParamBox(aPergs, "Lançamentos contábeis do SAP - filtros (em branco = todos)", @aRet)
			If lAbriuAmb
				RpcClearEnv()
			EndIf
			Return
		EndIf

		aFiltro := {AllTrim(aRet[1]), AllTrim(aRet[2]), "", aRet[3], aRet[4]}

		If !Empty(aFiltro[4]) .And. !Empty(aFiltro[5]) .And. aFiltro[5] < aFiltro[4]
			MsgStop("A 'Data ate' não pode ser menor que a 'Data de'.", "GLHSAP03")
			If lAbriuAmb
				RpcClearEnv()
			EndIf
			Return
		EndIf

	EndIf

	// Impede que duas execucoes do job rodem ao mesmo tempo
	If !LockByName("GLHSAP03", .F., .F.)
		ConOut("[GLHSAP03] Ja existe uma execucao em andamento. Saindo.")
		If !lJob
			MsgStop("A rotina já está sendo executada. Tente novamente em instantes.", "GLHSAP03")
		EndIf
		If lAbriuAmb
			RpcClearEnv()
		EndIf
		Return
	EndIf

	ConOut("[GLHSAP03] Inicio: " + DtoC(Date()) + " " + Time())

	// 18/12: todos os documentos do SAP viram lançamento contábil na CT2.
	// Não cria mais títulos (SE1/SE2).
	ProcCtb(aFiltro, @nDocCtb, @nOkCtb, @nErroCtb, @nDup, @nZpCtb, @nZpOk, @nMapOk)

	// 22/12: grava no Key Map o que está na CT2 e ainda não foi registrado
	ConfMapa(@nMapConf, @nMapPend)

	ConOut("[GLHSAP03] Fim: " + DtoC(Date()) + " " + Time() + ;
	       " - Documentos lidos: " + cValToChar(nDocCtb) + ;
	       " - Lanc. CT2 gravados: " + cValToChar(nOkCtb) + " - Com erro: " + cValToChar(nErroCtb) + ;
	       " - ZP lidos: " + cValToChar(nZpCtb) + " - ZP gravados: " + cValToChar(nZpOk) + ;
	       " - Ignorados (reenvio): " + cValToChar(nDup) + ;
	       " - Key Map gravados: " + cValToChar(nMapOk) + ;
	       " - Key Map na conferencia: " + cValToChar(nMapConf) + ;
	       " - Sem Key Map: " + cValToChar(nMapPend))

	UnLockByName("GLHSAP03", .F., .F.)

	// Pelo menu: mostra o resumo (o detalhe de cada lançamento fica na ZZL - GLHSAP07)
	If !lJob
		MsgInfo("Documentos lidos: " + cValToChar(nDocCtb) + CRLF + ;
		        "Lançamentos gravados na CT2: " + cValToChar(nOkCtb) + CRLF + ;
		        "   - sendo ZP (pagamento): " + cValToChar(nZpCtb) + " lidos / " + cValToChar(nZpOk) + " gravados" + CRLF + ;
		        "Com erro: " + cValToChar(nErroCtb) + CRLF + ;
		        "Registrados no Key Map (DOC_MAPPING): " + cValToChar(nMapOk) + CRLF + ;
		        "   - que faltavam e foram gravados na conferência: " + cValToChar(nMapConf) + CRLF + ;
		        "   - na CT2 e ainda sem Key Map (ver erro no log): " + cValToChar(nMapPend) + CRLF + CRLF + ;
		        "Ignorados (já importados, reenvio do SAP): " + cValToChar(nDup) + CRLF + CRLF + ;
		        "Detalhes na tela de logs (GLHSAP07).", "GLHSAP03")
	EndIf

	If lAbriuAmb
		RpcClearEnv()
	EndIf

Return

/*
LeAprov - le as linhas pendentes da tabela de APPROVAL
Cada linha vira um array, na ordem do SELECT:
 [1] IFNUM    [2] IFITM    [3] TYPE     [4] CT2_KEY  [5] CODCLI
 [6] ZZLOJC   [7] CODFOR   [8] ZZLOJF   [9] VALOR    [10] DUEDATE
 [11] DOCDATE [12] HIST    [13] MOEDA   [14] CODBAR  [15] BELNR
 [16] BUDAT   [17] GJAHR
*/
Static Function LeAprov(aFiltro)

	Local cTabela := AllTrim(SuperGetMV("MV_XAPRTAB", .F., TAB_APR))
	Local cQry    := ""
	Local cAlias  := GetNextAlias()
	Local aRet    := {}

	// Filtros da tela (BELNR, IFNUM, tipo, data de, data até). No job vem vazio = todos
	Default aFiltro := {"", "", "", CtoD(""), CtoD("")}

	cQry := "SELECT " + CRLF
	cQry += "  IFNUM   = LTRIM(RTRIM(IFNUM)), " + CRLF
	cQry += "  IFITM   = LTRIM(RTRIM(IFITM)), " + CRLF
	// Tipo: TYPE da tabela; se vier vazio (documento do SAP), pelo KOART
	cQry += "  TIPO    = CASE WHEN LTRIM(RTRIM(ISNULL([TYPE], ''))) IN ('REC', 'PAY') THEN LTRIM(RTRIM([TYPE])) " + CRLF
	cQry += "                 WHEN KOART = 'D' THEN 'REC' " + CRLF
	cQry += "                 WHEN KOART = 'K' THEN 'PAY' " + CRLF
	cQry += "                 ELSE '' END, " + CRLF
	// Sem LTRIM: a chave comeca pela filial, que pode ser em branco
	cQry += "  CT2KEY  = ISNULL(RTRIM(CT2_KEY), ''), " + CRLF
	cQry += "  CODCLI  = ISNULL(LTRIM(RTRIM(CODCLI)), ''), " + CRLF
	cQry += "  ZZLOJC  = ISNULL(LTRIM(RTRIM(ZZLOJC)), ''), " + CRLF
	cQry += "  CODFOR  = ISNULL(LTRIM(RTRIM(CODFOR)), ''), " + CRLF
	cQry += "  ZZLOJF  = ISNULL(LTRIM(RTRIM(ZZLOJF)), ''), " + CRLF
	cQry += "  VALOR   = ISNULL(VALOR, 0), " + CRLF
	cQry += "  DUEDATE = ISNULL(CONVERT(VARCHAR(8), DUEDATE, 112), ''), " + CRLF
	cQry += "  DOCDATE = ISNULL(CONVERT(VARCHAR(8), DOCDATE, 112), ''), " + CRLF
	cQry += "  HIST    = ISNULL(LTRIM(RTRIM(HIST)), ''), " + CRLF
	cQry += "  MOEDA   = ISNULL(LTRIM(RTRIM(MOEDA)), ''), " + CRLF
	cQry += "  CODBAR  = ISNULL(LTRIM(RTRIM(CODBAR)), ''), " + CRLF
	cQry += "  BELNR   = ISNULL(LTRIM(RTRIM(BELNR)), ''), " + CRLF
	cQry += "  BUDAT   = ISNULL(LTRIM(RTRIM(BUDAT)), ''), " + CRLF
	cQry += "  GJAHR   = ISNULL(LTRIM(RTRIM(GJAHR)), '') " + CRLF
	cQry += "FROM " + cTabela + " " + CRLF
	cQry += "WHERE ISNULL([STATUS], '') = '' " + CRLF
	// Um título por linha do cliente/fornecedor que é fatura:
	// débito no receber (DC = 1) e crédito no pagar (DC = 2).
	// Com CT2_KEY: pelo TYPE. Sem CT2_KEY (documento do SAP): pelo KOART (D / K)
	cQry += "  AND ( ( ISNULL(CT2_KEY, '') <> '' " + CRLF
	cQry += "          AND ( ([TYPE] = 'REC' AND DC = '1') OR ([TYPE] = 'PAY' AND DC = '2') ) ) " + CRLF
	cQry += "     OR ( ISNULL(CT2_KEY, '') = '' " + CRLF
	cQry += "          AND ( (KOART = 'D' AND DC = '1') OR (KOART = 'K' AND DC = '2') ) ) ) " + CRLF
	// Filtros da tela (em branco = todos)
	If !Empty(aFiltro[1])
		cQry += "  AND LTRIM(RTRIM(BELNR)) = '" + StrTran(aFiltro[1], "'", "''") + "' " + CRLF
	EndIf
	If !Empty(aFiltro[2])
		cQry += "  AND LTRIM(RTRIM(IFNUM)) = '" + StrTran(aFiltro[2], "'", "''") + "' " + CRLF
	EndIf
	If !Empty(aFiltro[3])
		// Mesmo cálculo do TIPO do SELECT: TYPE da tabela; se vazio, pelo KOART
		cQry += "  AND (CASE WHEN LTRIM(RTRIM(ISNULL([TYPE], ''))) IN ('REC', 'PAY') THEN LTRIM(RTRIM([TYPE])) " + CRLF
		cQry += "            WHEN KOART = 'D' THEN 'REC' " + CRLF
		cQry += "            WHEN KOART = 'K' THEN 'PAY' " + CRLF
		cQry += "            ELSE '' END) = '" + aFiltro[3] + "' " + CRLF
	EndIf
	// Período pela data de lançamento no SAP (BUDAT, AAAAMMDD)
	If !Empty(aFiltro[4])
		cQry += "  AND LTRIM(RTRIM(BUDAT)) >= '" + DtoS(aFiltro[4]) + "' " + CRLF
	EndIf
	If !Empty(aFiltro[5])
		cQry += "  AND LTRIM(RTRIM(BUDAT)) <= '" + DtoS(aFiltro[5]) + "' " + CRLF
	EndIf
	cQry += "ORDER BY IFNUM, IFITM "

	DbUseArea(.T., "TOPCONN", TcGenQry(,, cQry), cAlias, .F., .T.)

	While !(cAlias)->(Eof())
		aAdd(aRet, { ;
			(cAlias)->IFNUM  , (cAlias)->IFITM  , (cAlias)->TIPO   , (cAlias)->CT2KEY , ;
			(cAlias)->CODCLI , (cAlias)->ZZLOJC , (cAlias)->CODFOR , (cAlias)->ZZLOJF , ;
			(cAlias)->VALOR  , (cAlias)->DUEDATE, (cAlias)->DOCDATE, (cAlias)->HIST   , ;
			(cAlias)->MOEDA  , (cAlias)->CODBAR , (cAlias)->BELNR  , (cAlias)->BUDAT  , ;
			(cAlias)->GJAHR   ;
		})
		(cAlias)->(DbSkip())
	EndDo

	(cAlias)->(DbCloseArea())

Return aRet

/*
MapeiaSE1 - monta os dados do titulo a receber a partir de uma linha
*/
Static Function MapeiaSE1(aLin, cErro)

	Local aDados   := {}
	Local cNaturez := AllTrim(SuperGetMV("MV_XAPRNTR", .F., ""))
	Local aChave   := {}

	If Empty(cNaturez)
		cErro := "Parametro MV_XAPRNTR (natureza a receber) nao preenchido."
		Return aDados
	EndIf

	If Empty(aLin[4])
		// Documento do SAP (sem CT2_KEY): monta a chave pelo documento SAP
		// Mesma ordem do QuebraChave: filial, cliente, loja, prefixo, número, parcela, tipo
		aChave := ChaveSAP(aLin, "E1", aLin[5], aLin[6], "cliente", @cErro)
	Else
		// E1_FILIAL+E1_CLIENTE+E1_LOJA+E1_PREFIXO+E1_NUM+E1_PARCELA+E1_TIPO
		aChave := QuebraChave(aLin[4], {"E1_FILIAL", "E1_CLIENTE", "E1_LOJA", "E1_PREFIXO", ;
		                                "E1_NUM", "E1_PARCELA", "E1_TIPO"}, @cErro)
	EndIf
	If !Empty(cErro)
		Return {}
	EndIf

	If aChave[1] <> xFilial("SE1")
		cErro := "Filial da chave (" + aChave[1] + ") diferente da filial do job (" + xFilial("SE1") + ")."
		Return {}
	EndIf

	// E1_ZZIFNU = IFNUM do SAP: usado depois para conferir na DOC MAP se o título foi contabilizado
	aDados := { ;
		{"E1_PREFIXO", aChave[4]                                   }, ;
		{"E1_NUM"    , aChave[5]                                   }, ;
		{"E1_PARCELA", aChave[6]                                   }, ;
		{"E1_TIPO"   , aChave[7]                                   }, ;
		{"E1_NATUREZ", cNaturez                                    }, ;
		{"E1_CLIENTE", aChave[2]                                   }, ;
		{"E1_LOJA"   , aChave[3]                                   }, ;
		{"E1_EMISSAO", DataAprov(aLin[11], DataAprov(aLin[16], dDataBase)) }, ;
		{"E1_VENCTO" , DataAprov(aLin[10], dDataBase)              }, ;
		{"E1_VALOR"  , aLin[9]                                     }, ;
		{"E1_MOEDA"  , MoedaAprov(aLin[13])                        }, ;
		{"E1_HIST"   , Left(aLin[12], TamSX3("E1_HIST")[1])        }, ;
		{"E1_ZZIFNU" , aLin[1]                                     }  ;
	}

Return aDados

/*
MapeiaSE2 - monta os dados do titulo a pagar a partir de uma linha
*/
Static Function MapeiaSE2(aLin, cErro)

	Local aDados   := {}
	Local cNaturez := AllTrim(SuperGetMV("MV_XAPRNTP", .F., ""))
	Local aChave   := {}

	If Empty(cNaturez)
		cErro := "Parametro MV_XAPRNTP (natureza a pagar) nao preenchido."
		Return aDados
	EndIf

	If Empty(aLin[4])
		// Documento do SAP (sem CT2_KEY): monta a chave pelo documento SAP
		aChave := ChaveSAP(aLin, "E2", aLin[7], aLin[8], "fornecedor", @cErro)
		If Empty(cErro)
			// ChaveSAP devolve filial, parceiro, loja, prefixo, número, parcela, tipo:
			// coloca na ordem da chave da SE2 (filial, prefixo, número, parcela, tipo, fornecedor, loja)
			aChave := {aChave[1], aChave[4], aChave[5], aChave[6], aChave[7], aChave[2], aChave[3]}
		EndIf
	Else
		// E2_FILIAL+E2_PREFIXO+E2_NUM+E2_PARCELA+E2_TIPO+E2_FORNECE+E2_LOJA
		aChave := QuebraChave(aLin[4], {"E2_FILIAL", "E2_PREFIXO", "E2_NUM", "E2_PARCELA", ;
		                                "E2_TIPO", "E2_FORNECE", "E2_LOJA"}, @cErro)
	EndIf
	If !Empty(cErro)
		Return {}
	EndIf

	If aChave[1] <> xFilial("SE2")
		cErro := "Filial da chave (" + aChave[1] + ") diferente da filial do job (" + xFilial("SE2") + ")."
		Return {}
	EndIf

	// E2_ZZIFNU = IFNUM do SAP: usado depois para conferir na DOC MAP se o título foi contabilizado
	aDados := { ;
		{"E2_PREFIXO", aChave[2]                                   }, ;
		{"E2_NUM"    , aChave[3]                                   }, ;
		{"E2_PARCELA", aChave[4]                                   }, ;
		{"E2_TIPO"   , aChave[5]                                   }, ;
		{"E2_NATUREZ", cNaturez                                    }, ;
		{"E2_FORNECE", aChave[6]                                   }, ;
		{"E2_LOJA"   , aChave[7]                                   }, ;
		{"E2_EMISSAO", DataAprov(aLin[11], DataAprov(aLin[16], dDataBase)) }, ;
		{"E2_VENCTO" , DataAprov(aLin[10], dDataBase)              }, ;
		{"E2_VALOR"  , aLin[9]                                     }, ;
		{"E2_MOEDA"  , MoedaAprov(aLin[13])                        }, ;
		{"E2_HIST"   , Left(aLin[12], TamSX3("E2_HIST")[1])        }, ;
		{"E2_ZZIFNU" , aLin[1]                                     }  ;
	}

	// Codigo de barras, se veio
	If !Empty(aLin[14])
		aAdd(aDados, {"E2_CODBAR", aLin[14]})
	EndIf

Return aDados

/*
ChaveSAP - chave do título para documento que nasceu no SAP (sem CT2_KEY)
cPref    : "E1" (receber) ou "E2" (pagar)
cParc/cLj: código e loja do cliente/fornecedor (já convertidos pelo SAP/EAI)
Retorno  : {filial, parceiro, loja, prefixo, número, parcela, tipo}
SUPOSIÇÃO (09/12, a confirmar com a Glovis):
 - prefixo = MV_XAPRPRF (padrão SAP)
 - número  = 9 últimos dígitos do BELNR (se vazio, do IFNUM)
 - parcela = IFITM (item do documento)
 - tipo    = MV_XAPRTIP (padrão NF)
*/
Static Function ChaveSAP(aLin, cPref, cParc, cLj, cNomePar, cErro)

	Local cPrefixo := AllTrim(SuperGetMV("MV_XAPRPRF", .F., "SAP"))
	Local cTipo    := AllTrim(SuperGetMV("MV_XAPRTIP", .F., "NF"))
	Local cDocSap  := IIf(Empty(aLin[15]), aLin[1], aLin[15])
	Local nTamNum  := TamSX3(cPref + "_NUM")[1]
	Local nTamPar  := TamSX3(cPref + "_PARCELA")[1]

	If Empty(cParc)
		cErro := "Documento SAP " + aLin[1] + "/" + aLin[2] + " sem " + cNomePar + ;
		         " do Protheus (falta o de-para do PARTNER)."
		Return {}
	EndIf

Return { ;
	xFilial(IIf(cPref == "E1", "SE1", "SE2")), ;
	PadR(cParc, TamSX3(IIf(cPref == "E1", "E1_CLIENTE", "E2_FORNECE"))[1]), ;
	PadR(cLj  , TamSX3(cPref + "_LOJA")[1]), ;
	PadR(cPrefixo, TamSX3(cPref + "_PREFIXO")[1]), ;
	PadR(Right(AllTrim(cDocSap), nTamNum), nTamNum), ;
	PadR(Right(AllTrim(aLin[2]), nTamPar), nTamPar), ;
	PadR(cTipo, TamSX3(cPref + "_TIPO")[1]) ;
}

/*
QuebraChave - separa a chave (CT2_KEY) nos campos informados,
usando o tamanho de cada campo no dicionario (SX3). Assim funciona
em qualquer base, mesmo com tamanhos de campo diferentes.
*/
Static Function QuebraChave(cChave, aCampos, cErro)

	Local aRet    := {}
	Local nPos    := 1
	Local nTam    := 0
	Local nTotal  := 0
	Local nI      := 0

	For nI := 1 To Len(aCampos)
		nTotal += TamSX3(aCampos[nI])[1]
	Next nI

	// A coluna CT2_KEY tem 200 posicoes, e a query devolve o campo
	// completado com espacos ate esse tamanho: tira os do fim
	cChave := RTrim(cChave)

	If Len(cChave) > nTotal
		cErro := "CT2_KEY maior que o esperado (" + cValToChar(Len(cChave)) + ;
		         " posicoes, esperado " + cValToChar(nTotal) + "): " + cChave
		Return {}
	EndIf

	// O RTRIM do SQL pode ter cortado os brancos do fim: completa
	cChave := PadR(cChave, nTotal)

	For nI := 1 To Len(aCampos)
		nTam := TamSX3(aCampos[nI])[1]
		aAdd(aRet, SubStr(cChave, nPos, nTam))
		nPos += nTam
	Next nI

Return aRet

/*
DataAprov - converte AAAAMMDD em data; se vier vazio ou inválido usa o padrao
(o SAP manda data vazia como '00000000', que vira uma data em branco)
*/
Static Function DataAprov(cData, dPadrao)

	Local dData := IIf(Empty(cData), CtoD(""), StoD(AllTrim(cData)))

Return IIf(Empty(dData), dPadrao, dData)

/*
MoedaAprov - converte a moeda do SAP no numero da moeda do Protheus
VERIFICAR: hoje tudo vai como moeda 1 (BRL)
*/
Static Function MoedaAprov(cMoeda)

	Local nMoeda := 1

	If !Empty(cMoeda) .And. Upper(cMoeda) <> "BRL"
		ConOut("[GLHSAP03] Moeda " + cMoeda + " ainda nao tratada. Gravando como moeda 1.")
	EndIf

Return nMoeda

/*
ProcCtb - etapa da CT2: lê os documentos SA sem cliente/fornecedor e
os documentos ZP (pagamento) e grava um lançamento contábil por
documento (IFNUM).
Devolve por referência: documentos lidos, gravados e com erro,
e quantos ZP foram lidos (nZpCtb) e gravados (nZpOk).
*/
Static Function ProcCtb(aFiltro, nDocCtb, nOkCtb, nErroCtb, nDup, nZpCtb, nZpOk, nMapOk)

	Local aDocs   := LeDocCtb(aFiltro)
	Local nI      := 0
	Local cErro   := ""
	Local lOk     := .F.
	Local nRecCt2 := 0
	Local aEnvio  := {}
	Local cDocGrv := ""   // documento que a CTBA102 deu ao lançamento
	Local cIfnAnt := ""
	Local cMsgLog := ""
	Local cErrMap := ""

	nDocCtb := Len(aDocs)
	ConOut("[GLHSAP03] Documentos para a CT2: " + cValToChar(nDocCtb))

	For nI := 1 To Len(aDocs)

		cErro   := ""
		nRecCt2 := 0
		aEnvio  := {}
		cDocGrv := ""
		cErrMap := ""

		// Conta os documentos de pagamento (BLART ZP)
		If aDocs[nI][6] == "ZP"
			nZpCtb++
		EndIf

		// Reenvio do SAP: o mesmo documento já foi lançado por outro IFNUM
		cIfnAnt := JaImport(aDocs[nI][1], aDocs[nI][2], aDocs[nI][5], "")
		If !Empty(cIfnAnt)
			nDup++
			MarcaDoc(aDocs[nI][1], "D")
			U_GLH07LOG("10", "1", ;
			           "Ignorado: documento ja lancado pelo IFNUM " + cIfnAnt + " (reenvio do SAP)", ;
			           "CT2", xFilial("CT2"), aDocs[nI][1], 0, ;
			           {{"IFNUM", aDocs[nI][1]}, {"BELNR", aDocs[nI][2]}}, ;
			           "Ja lancado pelo IFNUM " + cIfnAnt, "GLHSAP03")
			Loop
		EndIf

		lOk := GrvLancCtb(aDocs[nI], @cErro, @nRecCt2, @aEnvio, @cDocGrv)

		If lOk
			nOkCtb++
			If aDocs[nI][6] == "ZP"
				nZpOk++
			EndIf
			MarcaDoc(aDocs[nI][1], "S")
			// Registra o lançamento no Key Map (SAP_KEY x TOTVS_KEY x CT2_KEY)
			If GrvMapa(aDocs[nI][1], aDocs[nI][7], nRecCt2, @cErrMap)
				nMapOk++
			Else
				ConOut("[GLHSAP03] ERRO Key Map " + aDocs[nI][1] + ": " + cErrMap)
			EndIf
		Else
			nErroCtb++
			MarcaDoc(aDocs[nI][1], "E")
			ConOut("[GLHSAP03] ERRO CT2 " + aDocs[nI][1] + ": " + cErro)
		EndIf

		// Mensagem do log: avisa também se o lançamento gravou mas o Key Map não
		If lOk
			cMsgLog := "Lancamento contabil gravado com sucesso - doc " + cDocGrv
			If !Empty(cErrMap)
				cMsgLog += " - ERRO no Key Map: " + cErrMap
			EndIf
		Else
			cMsgLog := cErro
		EndIf

		// Log na ZZL: 10 = Lanc. Contabil SAP. Chave = IFNUM (o documento inteiro)
		U_GLH07LOG("10", IIf(lOk, "1", "2"), cMsgLog, ;
		           "CT2", xFilial("CT2"), aDocs[nI][1], nRecCt2, ;
		           aEnvio, cMsgLog, "GLHSAP03")

	Next nI

Return

/*
LeDocCtb - lê os documentos pendentes que viram lançamento contábil.
18/12: todos os documentos pendentes (qualquer BLART / KOART).
Devolve um item por documento:
 { IFNUM, BELNR, BUDAT, { linhas }, GJAHR, BLART, CT2_KEY }
 CT2_KEY: o primeiro CT2_KEY preenchido nas linhas do documento (ou vazio)
Cada linha: { IFITM, DC, DEBITO, CREDIT, CCUSTO, VALOR, TEXTO, FILIAL }
*/
Static Function LeDocCtb(aFiltro)

	Local cTabela := AllTrim(SuperGetMV("MV_XAPRTAB", .F., TAB_APR))
	Local cQry    := ""
	Local cAlias  := GetNextAlias()
	Local aRet    := {}
	Local cDocAnt := ""

	cQry := "SELECT " + CRLF
	cQry += "  IFNUM  = LTRIM(RTRIM(A.IFNUM)), " + CRLF
	cQry += "  IFITM  = LTRIM(RTRIM(A.IFITM)), " + CRLF
	cQry += "  BELNR  = ISNULL(LTRIM(RTRIM(A.BELNR)), ''), " + CRLF
	cQry += "  BUDAT  = ISNULL(LTRIM(RTRIM(A.BUDAT)), ''), " + CRLF
	cQry += "  GJAHR  = ISNULL(LTRIM(RTRIM(A.GJAHR)), ''), " + CRLF
	cQry += "  BLART  = ISNULL(LTRIM(RTRIM(A.BLART)), ''), " + CRLF
	cQry += "  DC     = ISNULL(LTRIM(RTRIM(A.DC)), ''), " + CRLF
	cQry += "  DEBITO = ISNULL(LTRIM(RTRIM(A.DEBITO)), ''), " + CRLF
	cQry += "  CREDIT = ISNULL(LTRIM(RTRIM(A.CREDIT)), ''), " + CRLF
	cQry += "  CCUSTO = ISNULL(LTRIM(RTRIM(A.CCUSTO)), ''), " + CRLF
	cQry += "  VALOR  = ISNULL(A.VALOR, 0), " + CRLF
	// Histórico: texto do item; se vazio, o do cabeçalho
	cQry += "  TEXTO  = ISNULL(NULLIF(LTRIM(RTRIM(A.SGTXT)), ''), ISNULL(LTRIM(RTRIM(A.BKTXT)), '')), " + CRLF
	cQry += "  FILIAL = ISNULL(LTRIM(RTRIM(A.FILIAL)), ''), " + CRLF
	// Sem LTRIM: a chave começa pela filial, que pode vir em branco
	cQry += "  CT2KEY = ISNULL(RTRIM(A.CT2_KEY), '') " + CRLF
	cQry += "FROM " + cTabela + " A " + CRLF
	// 18/12: todos os documentos pendentes vão para a CT2 (qualquer BLART)
	cQry += "WHERE ISNULL(A.[STATUS], '') = '' " + CRLF
	// Só os documentos da filial em que o job está rodando
	cQry += "  AND (ISNULL(A.FILIAL, '') = '' OR LTRIM(RTRIM(A.FILIAL)) = '" + AllTrim(cFilAnt) + "') " + CRLF
	// Filtros da tela (em branco = todos)
	If !Empty(aFiltro[1])
		cQry += "  AND LTRIM(RTRIM(A.BELNR)) = '" + StrTran(aFiltro[1], "'", "''") + "' " + CRLF
	EndIf
	If !Empty(aFiltro[2])
		cQry += "  AND LTRIM(RTRIM(A.IFNUM)) = '" + StrTran(aFiltro[2], "'", "''") + "' " + CRLF
	EndIf
	If !Empty(aFiltro[4])
		cQry += "  AND LTRIM(RTRIM(A.BUDAT)) >= '" + DtoS(aFiltro[4]) + "' " + CRLF
	EndIf
	If !Empty(aFiltro[5])
		cQry += "  AND LTRIM(RTRIM(A.BUDAT)) <= '" + DtoS(aFiltro[5]) + "' " + CRLF
	EndIf
	cQry += "ORDER BY A.IFNUM, A.IFITM "

	DbUseArea(.T., "TOPCONN", TcGenQry(,, cQry), cAlias, .F., .T.)

	While !(cAlias)->(Eof())

		// Documento novo: abre um item com as linhas vazias
		If (cAlias)->IFNUM <> cDocAnt
			aAdd(aRet, {(cAlias)->IFNUM, (cAlias)->BELNR, (cAlias)->BUDAT, {}, (cAlias)->GJAHR, (cAlias)->BLART, ""})
			cDocAnt := (cAlias)->IFNUM
		EndIf

		// Guarda o CT2_KEY do documento (o primeiro que vier preenchido)
		If Empty(aTail(aRet)[7]) .And. !Empty((cAlias)->CT2KEY)
			aTail(aRet)[7] := (cAlias)->CT2KEY
		EndIf

		aAdd(aTail(aRet)[4], { ;
			(cAlias)->IFITM , (cAlias)->DC    , (cAlias)->DEBITO, (cAlias)->CREDIT, ;
			(cAlias)->CCUSTO, (cAlias)->VALOR , (cAlias)->TEXTO , (cAlias)->FILIAL  ;
		})

		(cAlias)->(DbSkip())
	EndDo

	(cAlias)->(DbCloseArea())

Return aRet

/*
GrvLancCtb - grava UM documento SA ou ZP como lançamento contábil (CTBA102)
aDoc   : { IFNUM, BELNR, BUDAT, { linhas }, GJAHR, BLART } (ver LeDocCtb)
cErro  : (por referência) mensagem de erro, quando falhar
nRec   : (por referência) RECNO da primeira linha gravada na CT2
aEnvio : (por referência) o que foi enviado ao ExecAuto, para o log
cDocGrv: (por referência) número do documento que a CTBA102 gravou
Retorno: .T. gravou / .F. não gravou
*/
Static Function GrvLancCtb(aDoc, cErro, nRec, aEnvio, cDocGrv)

	Local aArea    := GetArea()
	Local cLote    := PadR(AllTrim(SuperGetMV("MV_XAPRLOT", .F., "SAP001")), TamSX3("CT2_LOTE")[1])
	Local cSbLote  := PadR("001", TamSX3("CT2_SBLOTE")[1])
	Local nTamDoc  := TamSX3("CT2_DOC")[1]
	Local cDoc     := ""
	Local dData    := DataAprov(aDoc[3], CtoD(""))
	Local aLinhas  := aDoc[4]
	Local aCab     := {}
	Local aItens   := {}
	Local aItem    := {}
	Local nI       := 0
	Local nTotDeb  := 0
	Local nTotCrd  := 0
	Local cConta   := ""
	Local cCCusto  := ""
	Local cHist    := ""
	Local lRet     := .F.

	Private lMsErroAuto    := .F.
	Private lMsHelpAuto    := .T.
	Private lAutoErrNoFile := .T.

	// Documento: 6 últimos dígitos do BELNR (se vazio, do IFNUM)
	cDoc := IIf(Empty(aDoc[2]), aDoc[1], aDoc[2])
	cDoc := PadL(Right(AllTrim(cDoc), nTamDoc), nTamDoc, "0")

	// 1) Confere os dados antes de chamar a rotina padrão
	If Empty(dData)
		cErro := "Documento " + aDoc[1] + " sem data de lançamento (BUDAT)."
		RestArea(aArea)
		Return .F.
	EndIf

	CT1->(DbSetOrder(1))   // CT1_FILIAL + CT1_CONTA
	CTT->(DbSetOrder(1))   // CTT_FILIAL + CTT_CUSTO

	For nI := 1 To Len(aLinhas)

		// DC 1 = débito (conta da coluna DEBITO) / DC 2 = crédito (coluna CREDIT)
		If aLinhas[nI][2] == "1"
			cConta  := aLinhas[nI][3]
			nTotDeb += aLinhas[nI][6]
		ElseIf aLinhas[nI][2] == "2"
			cConta  := aLinhas[nI][4]
			nTotCrd += aLinhas[nI][6]
		Else
			cErro := "Item " + aLinhas[nI][1] + " com DC invalido (" + aLinhas[nI][2] + ")."
			RestArea(aArea)
			Return .F.
		EndIf

		If Empty(cConta)
			cErro := "Item " + aLinhas[nI][1] + " sem conta contabil do Protheus (coluna " + ;
			         IIf(aLinhas[nI][2] == "1", "DEBITO", "CREDIT") + " vazia)."
			RestArea(aArea)
			Return .F.
		EndIf

		If !CT1->(DbSeek(xFilial("CT1") + PadR(cConta, TamSX3("CT1_CONTA")[1])))
			cErro := "Item " + aLinhas[nI][1] + ": conta " + cConta + " nao existe na CT1."
			RestArea(aArea)
			Return .F.
		EndIf

		cCCusto := aLinhas[nI][5]
		If !Empty(cCCusto) .And. !CTT->(DbSeek(xFilial("CTT") + PadR(cCCusto, TamSX3("CTT_CUSTO")[1])))
			cErro := "Item " + aLinhas[nI][1] + ": centro de custo " + cCCusto + " nao existe na CTT."
			RestArea(aArea)
			Return .F.
		EndIf

		If aLinhas[nI][6] <= 0
			cErro := "Item " + aLinhas[nI][1] + " com valor zerado ou negativo."
			RestArea(aArea)
			Return .F.
		EndIf

	Next nI

	// O lançamento só pode ser gravado se o débito fechar com o crédito
	If Round(nTotDeb, 2) <> Round(nTotCrd, 2)
		cErro := "Documento " + aDoc[1] + " nao fecha: debito " + AllTrim(Transform(nTotDeb, "@E 999,999,999.99")) + ;
		         " x credito " + AllTrim(Transform(nTotCrd, "@E 999,999,999.99")) + "."
		RestArea(aArea)
		Return .F.
	EndIf

	// 2) Lançamento repetido: a CTBA102 dá o próximo número livre do lote
	//    (não usa o cDoc), então a trava de duplicidade é pelo BELNR
	//    na tabela de APPROVAL (JaImport, chamado no ProcCtb)

	// 3) Monta o cabeçalho e os itens no formato do ExecAuto
	aCab := { ;
		{"DDATALANC" , dData  , Nil}, ;
		{"CLOTE"     , cLote  , Nil}, ;
		{"CSUBLOTE"  , cSbLote, Nil}, ;
		{"CDOC"      , cDoc   , Nil}, ;
		{"CPADRAO"   , ""     , Nil}, ;
		{"NTOTINF"   , 0      , Nil}, ;
		{"NTOTINFLOT", 0      , Nil}  ;
	}

	For nI := 1 To Len(aLinhas)

		// Histórico: "SAP" + documento + texto do SAP, cortado no tamanho do campo
		cHist := "SAP " + AllTrim(aDoc[2]) + IIf(Empty(aLinhas[nI][7]), "", " " + aLinhas[nI][7])
		cHist := Left(cHist, TamSX3("CT2_HIST")[1])

		// CT2_ZZIFNU = IFNUM do documento SAP (todas as linhas do lançamento)
		// CT2_ZZIFTM = IFITM, o item do documento SAP que virou esta linha
		aItem := { ;
			{"CT2_FILIAL", xFilial("CT2")                        , Nil}, ;
			{"CT2_LINHA" , StrZero(nI, TamSX3("CT2_LINHA")[1])   , Nil}, ;
			{"CT2_MOEDLC", "01"                                  , Nil}, ;
			{"CT2_DC"    , aLinhas[nI][2]                        , Nil}, ;
			{"CT2_VALOR" , aLinhas[nI][6]                        , Nil}, ;
			{"CT2_HP"    , ""                                    , Nil}, ;
			{"CT2_HIST"  , cHist                                 , Nil}, ;
			{"CT2_TPSALD", "1"                                   , Nil}, ;
			{"CT2_ORIGEM", "GLHSAP03"                            , Nil}, ;
			{"CT2_ZZSAP ", "1"                                   , Nil}, ;
			{"CT2_ZZIFNU", aDoc[1]                               , Nil}, ;
			{"CT2_ZZIFTM", aLinhas[nI][1]                        , Nil}  ;
		}

		If aLinhas[nI][2] == "1"
			aAdd(aItem, {"CT2_DEBITO", aLinhas[nI][3], Nil})
			If !Empty(aLinhas[nI][5])
				aAdd(aItem, {"CT2_CCD", aLinhas[nI][5], Nil})
			EndIf
		Else
			aAdd(aItem, {"CT2_CREDIT", aLinhas[nI][4], Nil})
			If !Empty(aLinhas[nI][5])
				aAdd(aItem, {"CT2_CCC", aLinhas[nI][5], Nil})
			EndIf
		EndIf

		aAdd(aItens, aItem)

	Next nI

	// O que foi enviado, para o log: IFNUM, cabeçalho e os itens
	aAdd(aEnvio, {"IFNUM", aDoc[1]})
	aEval(aCab, {|x| aAdd(aEnvio, x)})
	For nI := 1 To Len(aItens)
		aEval(aItens[nI], {|x| aAdd(aEnvio, x)})
	Next nI

	// 4) Grava pela rotina padrão (3 = inclusão)
	MsExecAuto({|x, y, z| CTBA102(x, y, z)}, aCab, aItens, 3)

	If lMsErroAuto
		cErro := LeErroAuto()
	Else
		lRet := .T.
		// Acha o lançamento gravado (o número do documento é a CTBA102 que escolhe)
		nRec := LocCt2(dData, cLote, cSbLote, aDoc[1], aDoc[2], @cDocGrv, .T.)
	EndIf

	RestArea(aArea)

Return lRet

/*
JaImport - o SAP reenviou um documento que já foi importado?
Procura o mesmo BELNR + GJAHR com STATUS S em OUTRO IFNUM.
cIfItm: para títulos, o mesmo item (IFITM); vazio = qualquer item (CT2)
Retorno: o IFNUM que já importou, ou vazio
*/
Static Function JaImport(cIfNum, cBelnr, cGjahr, cIfItm)

	Local cTabela := AllTrim(SuperGetMV("MV_XAPRTAB", .F., TAB_APR))
	Local cQry    := ""
	Local cAlias  := ""
	Local cRet    := ""

	If Empty(cBelnr)
		Return ""
	EndIf

	cAlias := GetNextAlias()

	cQry := "SELECT TOP 1 IFNUM = LTRIM(RTRIM(IFNUM)) " + CRLF
	cQry += "FROM " + cTabela + " " + CRLF
	cQry += "WHERE LTRIM(RTRIM(BELNR)) = '" + StrTran(cBelnr, "'", "''") + "' " + CRLF
	cQry += "  AND ISNULL(LTRIM(RTRIM(GJAHR)), '') = '" + StrTran(cGjahr, "'", "''") + "' " + CRLF
	cQry += "  AND LTRIM(RTRIM(IFNUM)) <> '" + StrTran(cIfNum, "'", "''") + "' " + CRLF
	cQry += "  AND [STATUS] = 'S' " + CRLF
	If !Empty(cIfItm)
		cQry += "  AND LTRIM(RTRIM(IFITM)) = '" + StrTran(cIfItm, "'", "''") + "' " + CRLF
	EndIf
	cQry += "ORDER BY LASTDATE, LASTTIME "

	DbUseArea(.T., "TOPCONN", TcGenQry(,, cQry), cAlias, .F., .T.)
	If !(cAlias)->(Eof())
		cRet := AllTrim((cAlias)->IFNUM)
	EndIf
	(cAlias)->(DbCloseArea())

Return cRet

/*
GrvMapa - registra o lançamento gravado na TOTVS_IF_RC_DOC_MAPPING (Key Map)
cSapKey : IFNUM do SAP (SAP_KEY, chave da tabela)
cCt2Key : CT2_KEY que veio na APPROVAL (vazio = grava NULL)
nRecCt2 : RECNO da primeira linha do lançamento na CT2
cErro   : (por referência) mensagem de erro
Só inclui. Se o SAP_KEY já existir, NÃO altera (devolve erro):
o registro que já existe é de outro lançamento e não pode ser perdido.
Retorno: .T. gravou / .F. não gravou
*/
Static Function GrvMapa(cSapKey, cCt2Key, nRecCt2, cErro)

	Local aArea     := GetArea()
	Local cTabMap   := AllTrim(SuperGetMV("MV_XMAPTAB", .F., TAB_MAP))
	Local cTotvsKey := ""
	Local cCpoCt2   := ""
	Local cSql      := ""
	Local cQry      := ""
	Local cAlias    := ""
	Local lExiste   := .F.

	cSapKey := AllTrim(cSapKey)
	cCt2Key := RTrim(cCt2Key)

	If nRecCt2 <= 0
		cErro := "Lancamento nao localizado na CT2 para montar o TOTVS_KEY."
		RestArea(aArea)
		Return .F.
	EndIf

	// TOTVS_KEY: 'TOT' + filial + data + lote + sublote + documento (igual ao IFNUM da ZZJ)
	CT2->(DbGoTo(nRecCt2))
	cTotvsKey := "TOT" + CT2->CT2_FILIAL + DtoS(CT2->CT2_DATA) + CT2->CT2_LOTE + CT2->CT2_SBLOTE + CT2->CT2_DOC

	// CT2_KEY: só se veio na APPROVAL; senão grava NULL
	cCpoCt2 := IIf(Empty(cCt2Key), "NULL", "'" + StrTran(cCt2Key, "'", "''") + "'")

	// Já existe esse SAP_KEY? (reprocessamento)
	cAlias := GetNextAlias()
	cQry := "SELECT COUNT(*) QTD FROM " + cTabMap + " " + ;
	        "WHERE SAP_KEY = '" + StrTran(cSapKey, "'", "''") + "' "
	DbUseArea(.T., "TOPCONN", TcGenQry(,, cQry), cAlias, .F., .T.)
	lExiste := (cAlias)->QTD > 0
	(cAlias)->(DbCloseArea())

	If lExiste
		cErro := "SAP_KEY " + cSapKey + " ja existe no Key Map. Registro nao alterado."
		RestArea(aArea)
		Return .F.
	EndIf

	cSql := "INSERT INTO " + cTabMap + " (SAP_KEY, TOTVS_KEY, CT2_KEY, SENDYN) " + ;
	        "VALUES ('" + StrTran(cSapKey, "'", "''") + "', '" + cTotvsKey + "', " + cCpoCt2 + ", '')"

	If TcSqlExec(cSql) < 0
		cErro := "Erro ao gravar no Key Map: " + TcSqlError()
		RestArea(aArea)
		Return .F.
	EndIf

	RestArea(aArea)

Return .T.

/*
ConfMapa - confere se todo documento do SAP que está na CT2 também está
no Key Map (DOC_MAPPING) e grava os que faltam.
Lê os documentos da APPROVAL já processados que não têm SAP_KEY no Key
Map e procura o lançamento de cada um na CT2. Não usa os filtros da
tela: confere todos. Não grava nada na CT2.
nMapConf: (por referência) quantos foram gravados agora
nMapPend: (por referência) quantos estão na CT2 e continuam sem Key Map
*/
Static Function ConfMapa(nMapConf, nMapPend)

	Local cTabela := AllTrim(SuperGetMV("MV_XAPRTAB", .F., TAB_APR))
	Local cTabMap := AllTrim(SuperGetMV("MV_XMAPTAB", .F., TAB_MAP))
	Local cLote   := PadR(AllTrim(SuperGetMV("MV_XAPRLOT", .F., "SAP001")), TamSX3("CT2_LOTE")[1])
	Local cSbLote := PadR("001", TamSX3("CT2_SBLOTE")[1])
	Local cQry    := ""
	Local cAlias  := GetNextAlias()
	Local aDocs   := {}
	Local nI      := 0
	Local nRecCt2 := 0
	Local cDocGrv := ""
	Local cErro   := ""

	cQry := "SELECT " + CRLF
	cQry += "  IFNUM  = LTRIM(RTRIM(A.IFNUM)), " + CRLF
	cQry += "  BELNR  = MAX(ISNULL(LTRIM(RTRIM(A.BELNR)), '')), " + CRLF
	cQry += "  BUDAT  = MAX(ISNULL(LTRIM(RTRIM(A.BUDAT)), '')), " + CRLF
	cQry += "  STADOC = MAX(LTRIM(RTRIM(A.[STATUS]))), " + CRLF
	// O primeiro CT2_KEY preenchido do documento (mesma regra do LeDocCtb)
	cQry += "  CT2KEY = ISNULL((SELECT TOP 1 RTRIM(B.CT2_KEY) FROM " + cTabela + " B " + CRLF
	cQry += "                    WHERE B.IFNUM = A.IFNUM AND ISNULL(B.CT2_KEY, '') <> '' " + CRLF
	cQry += "                    ORDER BY B.IFITM), '') " + CRLF
	cQry += "FROM " + cTabela + " A " + CRLF
	cQry += "WHERE ISNULL(A.[STATUS], '') <> '' " + CRLF
	cQry += "  AND (ISNULL(A.FILIAL, '') = '' OR LTRIM(RTRIM(A.FILIAL)) = '" + AllTrim(cFilAnt) + "') " + CRLF
	cQry += "  AND NOT EXISTS (SELECT 1 FROM " + cTabMap + " M " + CRLF
	cQry += "                   WHERE M.SAP_KEY = LTRIM(RTRIM(A.IFNUM))) " + CRLF
	cQry += "GROUP BY A.IFNUM " + CRLF
	cQry += "ORDER BY A.IFNUM "

	DbUseArea(.T., "TOPCONN", TcGenQry(,, cQry), cAlias, .F., .T.)

	While !(cAlias)->(Eof())
		aAdd(aDocs, {(cAlias)->IFNUM, (cAlias)->BELNR, (cAlias)->BUDAT, (cAlias)->STADOC, (cAlias)->CT2KEY})
		(cAlias)->(DbSkip())
	EndDo

	(cAlias)->(DbCloseArea())

	For nI := 1 To Len(aDocs)

		cErro   := ""
		cDocGrv := ""

		// Pelo histórico só procura se o documento foi gravado (STATUS S)
		nRecCt2 := LocCt2(DataAprov(aDocs[nI][3], CtoD("")), cLote, cSbLote, aDocs[nI][1], ;
		                  aDocs[nI][2], @cDocGrv, AllTrim(aDocs[nI][4]) == "S")

		// Não está na CT2 (deu erro, ou é título antigo da SE1/SE2): nada a registrar
		If nRecCt2 <= 0
			Loop
		EndIf

		If GrvMapa(aDocs[nI][1], aDocs[nI][5], nRecCt2, @cErro)
			nMapConf++
			MsgLogMap(aDocs[nI][1], "Lancamento contabil gravado com sucesso - doc " + cDocGrv + ;
			          " - Key Map gravado na conferencia")
		Else
			nMapPend++
			ConOut("[GLHSAP03] ERRO Key Map (conferencia) " + aDocs[nI][1] + ": " + cErro)
			MsgLogMap(aDocs[nI][1], "Lancamento contabil gravado com sucesso - doc " + cDocGrv + ;
			          " - ERRO no Key Map: " + cErro)
		EndIf

	Next nI

Return

/*
MsgLogMap - troca só a mensagem do log (ZZL, evento 10) do documento.
Não usa a U_GLH07LOG porque ela apagaria o que foi enviado (ZZL_LOGENV).
Só mexe em log de sucesso; se não existir log, não faz nada.
*/
Static Function MsgLogMap(cIfNum, cMsg)

	Local aArea  := GetArea()
	Local cAlias := GetNextAlias()
	Local cQry   := ""
	Local nRec   := 0

	cQry := "SELECT TOP 1 R_E_C_N_O_ RECZZL FROM " + RetSqlName("ZZL") + " "
	cQry += "WHERE ZZL_FILIAL = '" + xFilial("ZZL") + "' "
	cQry += "  AND ZZL_EVENTO = '10' AND ZZL_TABELA = 'CT2' AND ZZL_STATUS = '1' "
	cQry += "  AND ZZL_CHAVE = '" + StrTran(AllTrim(cIfNum), "'", "''") + "' "
	cQry += "  AND D_E_L_E_T_ = ' ' "
	cQry += "ORDER BY R_E_C_N_O_ DESC"

	DbUseArea(.T., "TOPCONN", TcGenQry(,, cQry), cAlias, .F., .T.)
	If !(cAlias)->(Eof())
		nRec := (cAlias)->RECZZL
	EndIf
	(cAlias)->(DbCloseArea())

	If nRec > 0
		DbSelectArea("ZZL")
		ZZL->(DbGoTo(nRec))
		RecLock("ZZL", .F.)
			ZZL->ZZL_MSG := Left(StrTran(cMsg, CRLF, " "), TamSX3("ZZL_MSG")[1])
		ZZL->(MsUnlock())
	EndIf

	RestArea(aArea)

Return

/*
LocCt2 - acha na CT2 o lançamento de um documento do SAP.
1) Pelo IFNUM (CT2_ZZIFNU), que é gravado em todas as linhas
2) Se não achar e lHist = .T., pelo histórico ("SAP " + BELNR), só em
   linhas sem CT2_ZZIFNU (lançamentos antigos, de antes do campo existir)
Devolve o RECNO da primeira linha e, por referência, o documento.
*/
Static Function LocCt2(dData, cLote, cSbLote, cIfNum, cBelnr, cDocGrv, lHist)

	Local cBase  := ""
	Local cQry   := ""
	Local cAlias := ""
	Local cOrdem := "ORDER BY CT2_DOC DESC, R_E_C_N_O_ "   // o documento mais recente
	Local nRec   := 0
	Local nI     := 0

	cBase := "SELECT TOP 1 CT2_DOC, R_E_C_N_O_ AS RECCT2 " + CRLF
	cBase += "FROM " + RetSqlName("CT2") + " " + CRLF
	cBase += "WHERE CT2_FILIAL = '" + xFilial("CT2") + "' " + CRLF
	cBase += "  AND CT2_DATA   = '" + DtoS(dData) + "' " + CRLF
	cBase += "  AND D_E_L_E_T_ = ' ' " + CRLF

	For nI := 1 To IIf(lHist .And. !Empty(cBelnr), 2, 1)

		If nI == 1
			cQry := cBase + "  AND CT2_ZZIFNU = '" + StrTran(AllTrim(cIfNum), "'", "''") + "' " + CRLF
		Else
			cQry := cBase + "  AND CT2_LOTE   = '" + cLote + "' " + CRLF
			cQry += "  AND CT2_SBLOTE = '" + cSbLote + "' " + CRLF
			cQry += "  AND CT2_ZZIFNU = ' ' " + CRLF
			cQry += "  AND CT2_HIST LIKE 'SAP " + StrTran(AllTrim(cBelnr), "'", "''") + "%' " + CRLF
		EndIf

		cAlias := GetNextAlias()
		DbUseArea(.T., "TOPCONN", TcGenQry(,, cQry + cOrdem), cAlias, .F., .T.)
		If !(cAlias)->(Eof())
			cDocGrv := (cAlias)->CT2_DOC
			nRec    := (cAlias)->RECCT2
		EndIf
		(cAlias)->(DbCloseArea())

		If nRec > 0
			Exit
		EndIf

	Next nI

Return nRec

/*
MarcaDoc - grava o STATUS em todas as linhas de um documento (IFNUM)
S = lançamento gravado / E = erro / D = duplicado (reenvio do SAP)
*/
Static Function MarcaDoc(cIfNum, cStatus)

	Local cTabela := AllTrim(SuperGetMV("MV_XAPRTAB", .F., TAB_APR))
	Local cSql    := ""

	cSql := "UPDATE " + cTabela + " " + ;
	        "SET [STATUS] = '" + cStatus + "', " + ;
	        "    LASTDATE = '" + DtoS(Date()) + "', " + ;
	        "    LASTTIME = '" + StrTran(Time(), ":", "") + "' " + ;
	        "WHERE IFNUM = '" + cIfNum + "' "

	If TcSqlExec(cSql) < 0
		ConOut("[GLHSAP03] ERRO ao gravar STATUS do documento " + cIfNum + ": " + TcSqlError())
	EndIf

Return

/*
MarcaAprov - grava o STATUS da linha lida (S = gravou / E = erro / D = duplicado)
*/
Static Function MarcaAprov(cIfNum, cIfItm, cStatus)

	Local cTabela := AllTrim(SuperGetMV("MV_XAPRTAB", .F., TAB_APR))
	Local cSql    := ""

	cSql := "UPDATE " + cTabela + " " + ;
	        "SET [STATUS] = '" + cStatus + "', " + ;
	        "    LASTDATE = '" + DtoS(Date()) + "', " + ;
	        "    LASTTIME = '" + StrTran(Time(), ":", "") + "' " + ;
	        "WHERE IFNUM = '" + cIfNum + "' AND IFITM = '" + cIfItm + "' "

	If TcSqlExec(cSql) < 0
		ConOut("[GLHSAP03] ERRO ao gravar STATUS: " + TcSqlError())
	EndIf

Return

/*
GrvTitRec - grava UM titulo a receber (SE1) pela FINA040
aDados : array { {"CAMPO", valor}, ... }
cErro  : (por referencia) mensagem de erro, quando falhar
Retorno: .T. gravou / .F. nao gravou
*/
Static Function GrvTitRec(aDados, cErro)

	Local aArea    := GetArea()
	Local cFilSE1  := xFilial("SE1")
	Local cPrefixo := PadR(PegaVal(aDados, "E1_PREFIXO", ""), TamSX3("E1_PREFIXO")[1])
	Local cNumero  := PadR(PegaVal(aDados, "E1_NUM"    , ""), TamSX3("E1_NUM")[1])
	Local cParcela := PadR(PegaVal(aDados, "E1_PARCELA", ""), TamSX3("E1_PARCELA")[1])
	Local cTipo    := PadR(PegaVal(aDados, "E1_TIPO"   , ""), TamSX3("E1_TIPO")[1])
	Local cCliente := PadR(PegaVal(aDados, "E1_CLIENTE", ""), TamSX3("E1_CLIENTE")[1])
	Local cLoja    := PadR(PegaVal(aDados, "E1_LOJA"   , ""), TamSX3("E1_LOJA")[1])
	Local cNaturez := PadR(PegaVal(aDados, "E1_NATUREZ", ""), TamSX3("E1_NATUREZ")[1])
	Local lRet     := .F.
	Local aAuto    := {}
	Local lSemCtb  := .F.
	Local aPergAnt := {}

	Private lMsErroAuto    := .F.
	Private lMsHelpAuto    := .T.
	Private lAutoErrNoFile := .T.

	// 1) Confere o que precisa existir antes de chamar a rotina padrao
	SA1->(DbSetOrder(1))   // A1_FILIAL + A1_COD + A1_LOJA
	If !SA1->(DbSeek(xFilial("SA1") + cCliente + cLoja))
		cErro := "Cliente " + AllTrim(cCliente) + "/" + AllTrim(cLoja) + " nao existe na SA1."
		RestArea(aArea)
		Return .F.
	EndIf

	SED->(DbSetOrder(1))   // ED_FILIAL + ED_CODIGO
	If !SED->(DbSeek(xFilial("SED") + cNaturez))
		cErro := "Natureza " + AllTrim(cNaturez) + " nao existe na SED."
		RestArea(aArea)
		Return .F.
	EndIf

	// 2) Nao grava de novo um titulo que ja existe
	SE1->(DbSetOrder(1))   // E1_FILIAL + E1_PREFIXO + E1_NUM + E1_PARCELA + E1_TIPO
	If SE1->(DbSeek(cFilSE1 + cPrefixo + cNumero + cParcela + cTipo))
		cErro := "Titulo " + AllTrim(cPrefixo) + "/" + AllTrim(cNumero) + " ja existe na SE1."
		RestArea(aArea)
		Return .F.
	EndIf

	// 3) Monta os dados no formato do ExecAuto
	aAuto := MontaAuto(aDados, "SE1")

	// RA (recebimento antecipado) exige banco, agencia e conta
	If AllTrim(cTipo) == "RA"
		If !BancoAdt(@aAuto, "CBCOAUTO", "CAGEAUTO", "CCTAAUTO", @cErro)
			RestArea(aArea)
			Return .F.
		EndIf
	EndIf

	// 4) Grava pela rotina padrao (3 = inclusao)
	// Título que veio do SAP (prefixo MV_XAPRPRF) já está contabilizado lá: não contabiliza aqui
	// FIN040: MV_PAR01 = Mostra Lanc Contab / MV_PAR03 = Contabiliza on line (2 = Não)
	lSemCtb := (AllTrim(cPrefixo) == AllTrim(SuperGetMV("MV_XAPRPRF", .F., "SAP")))
	If lSemCtb
		aPergAnt := AjustaPerg("FIN040", {{"MV_PAR01", 2}, {"MV_PAR03", 2}})
		Pergunte("FIN040", .F.)   // deixa os MV_PAR já com "Não" aqui também
	EndIf

	MsExecAuto({|x, y| FINA040(x, y)}, aAuto, 3)

	// Volta as perguntas do usuário como estavam
	If lSemCtb
		AjustaPerg("FIN040", aPergAnt)
	EndIf

	If lMsErroAuto
		cErro := LeErroAuto()
	Else
		lRet := .T.
	EndIf

	RestArea(aArea)

Return lRet

/*
GrvTitPag - grava UM titulo a pagar (SE2) pela FINA050
aDados : array { {"CAMPO", valor}, ... }
cErro  : (por referencia) mensagem de erro, quando falhar
Retorno: .T. gravou / .F. nao gravou
*/
Static Function GrvTitPag(aDados, cErro)

	Local aArea    := GetArea()
	Local cFilSE2  := xFilial("SE2")
	Local cPrefixo := PadR(PegaVal(aDados, "E2_PREFIXO", ""), TamSX3("E2_PREFIXO")[1])
	Local cNumero  := PadR(PegaVal(aDados, "E2_NUM"    , ""), TamSX3("E2_NUM")[1])
	Local cParcela := PadR(PegaVal(aDados, "E2_PARCELA", ""), TamSX3("E2_PARCELA")[1])
	Local cTipo    := PadR(PegaVal(aDados, "E2_TIPO"   , ""), TamSX3("E2_TIPO")[1])
	Local cFornece := PadR(PegaVal(aDados, "E2_FORNECE", ""), TamSX3("E2_FORNECE")[1])
	Local cLoja    := PadR(PegaVal(aDados, "E2_LOJA"   , ""), TamSX3("E2_LOJA")[1])
	Local cNaturez := PadR(PegaVal(aDados, "E2_NATUREZ", ""), TamSX3("E2_NATUREZ")[1])
	Local lRet     := .F.
	Local aAuto    := {}
	Local lSemCtb  := .F.
	Local aPergAnt := {}

	Private lMsErroAuto    := .F.
	Private lMsHelpAuto    := .T.
	Private lAutoErrNoFile := .T.

	// 1) Confere o que precisa existir antes de chamar a rotina padrao
	SA2->(DbSetOrder(1))   // A2_FILIAL + A2_COD + A2_LOJA
	If !SA2->(DbSeek(xFilial("SA2") + cFornece + cLoja))
		cErro := "Fornecedor " + AllTrim(cFornece) + "/" + AllTrim(cLoja) + " nao existe na SA2."
		RestArea(aArea)
		Return .F.
	EndIf

	SED->(DbSetOrder(1))   // ED_FILIAL + ED_CODIGO
	If !SED->(DbSeek(xFilial("SED") + cNaturez))
		cErro := "Natureza " + AllTrim(cNaturez) + " nao existe na SED."
		RestArea(aArea)
		Return .F.
	EndIf

	// 2) Nao grava de novo um titulo que ja existe
	SE2->(DbSetOrder(1))   // E2_FILIAL + E2_PREFIXO + E2_NUM + E2_PARCELA + E2_TIPO + E2_FORNECE + E2_LOJA
	If SE2->(DbSeek(cFilSE2 + cPrefixo + cNumero + cParcela + cTipo + cFornece + cLoja))
		cErro := "Titulo " + AllTrim(cPrefixo) + "/" + AllTrim(cNumero) + " ja existe na SE2."
		RestArea(aArea)
		Return .F.
	EndIf

	// 3) Monta os dados no formato do ExecAuto
	aAuto := MontaAuto(aDados, "SE2")

	// PA (pagamento antecipado) exige banco, agencia e conta
	If AllTrim(cTipo) == "PA"
		If !BancoAdt(@aAuto, "AUTBANCO", "AUTAGENCIA", "AUTCONTA", @cErro)
			RestArea(aArea)
			Return .F.
		EndIf
	EndIf

	// 4) Grava pela rotina padrao (3 = inclusao)
	// Título que veio do SAP (prefixo MV_XAPRPRF) já está contabilizado lá: não contabiliza aqui
	// FIN050: MV_PAR01 = Mostra Lanc Contab / MV_PAR04 = Contabiliza on Line (2 = Não)
	lSemCtb := (AllTrim(cPrefixo) == AllTrim(SuperGetMV("MV_XAPRPRF", .F., "SAP")))
	If lSemCtb
		aPergAnt := AjustaPerg("FIN050", {{"MV_PAR01", 2}, {"MV_PAR04", 2}})
		Pergunte("FIN050", .F.)   // deixa os MV_PAR já com "Não" aqui também
	EndIf

	MsExecAuto({|x, y, z| FINA050(x, y, z)}, aAuto, , 3)

	// Volta as perguntas do usuário como estavam
	If lSemCtb
		AjustaPerg("FIN050", aPergAnt)
	EndIf

	If lMsErroAuto
		cErro := LeErroAuto()
	Else
		lRet := .T.
	EndIf

	RestArea(aArea)

Return lRet

/*
BancoAdt - inclui banco, agencia e conta no ExecAuto dos titulos
de adiantamento (RA no receber / PA no pagar).
Os dados vem dos parametros MV_XAPRBCO, MV_XAPRAGE e MV_XAPRCTA
e o banco precisa existir na SA6.
*/
Static Function BancoAdt(aAuto, cCpoBco, cCpoAge, cCpoCta, cErro)

	Local cBanco   := PadR(AllTrim(SuperGetMV("MV_XAPRBCO", .F., "")), TamSX3("A6_COD")[1])
	Local cAgencia := PadR(AllTrim(SuperGetMV("MV_XAPRAGE", .F., "")), TamSX3("A6_AGENCIA")[1])
	Local cConta   := PadR(AllTrim(SuperGetMV("MV_XAPRCTA", .F., "")), TamSX3("A6_NUMCON")[1])

	If Empty(cBanco) .Or. Empty(cAgencia) .Or. Empty(cConta)
		cErro := "Parametros MV_XAPRBCO / MV_XAPRAGE / MV_XAPRCTA (banco do adiantamento) nao preenchidos."
		Return .F.
	EndIf

	SA6->(DbSetOrder(1))   // A6_FILIAL + A6_COD + A6_AGENCIA + A6_NUMCON
	If !SA6->(DbSeek(xFilial("SA6") + cBanco + cAgencia + cConta))
		cErro := "Banco " + AllTrim(cBanco) + "/" + AllTrim(cAgencia) + "/" + AllTrim(cConta) + " nao existe na SA6."
		Return .F.
	EndIf

	aAdd(aAuto, {cCpoBco, cBanco  , Nil})
	aAdd(aAuto, {cCpoAge, cAgencia, Nil})
	aAdd(aAuto, {cCpoCta, cConta  , Nil})

Return .T.

/*
MontaAuto - transforma { {"CAMPO", valor} } no formato do ExecAuto
{ {"CAMPO", valor, Nil} } e coloca na ordem do dicionario (SX3)
*/
Static Function MontaAuto(aDados, cAlias)

	Local aAuto := {}
	Local nI    := 0

	For nI := 1 To Len(aDados)
		aAdd(aAuto, {aDados[nI][1], aDados[nI][2], Nil})
	Next nI

Return FWVetByDic(aAuto, cAlias)

/*
PegaVal - devolve o valor de um campo do array de dados
*/
Static Function PegaVal(aDados, cCampo, xPadrao)

	Local nPos := aScan(aDados, {|x| AllTrim(Upper(x[1])) == cCampo})

Return IIf(nPos > 0, aDados[nPos][2], xPadrao)

/*
LeErroAuto - junta em texto o erro que o ExecAuto devolveu
*/
Static Function LeErroAuto()

	Local aLog  := GetAutoGRLog()
	Local cTxt  := ""
	Local nI    := 0

	For nI := 1 To Len(aLog)
		cTxt += AllTrim(aLog[nI]) + " "
	Next nI

Return AllTrim(cTxt)

/*
SchedDef - permite cadastrar o job U_GLHSAP03 no Schedule (SIGACFG)
*/
Static Function SchedDef()

	Local aParam := {}

	// Tipo "P" = Processo, sem pergunte (SX1), sem alias, sem ordem
	aParam := {"P", "PARAMDEF", "", {}, ""}

Return aParam

/*
AjustaPerg - muda os MV_PAR de uma pergunta (SX1) e devolve os
valores anteriores, para restaurar depois chamando de novo com eles.
Grava no profile do usuário (SetMVValue), porque a rotina padrão
(FINA040/FINA050) lê a pergunta de novo e ignoraria só a variável.
aPars: { {"MV_PAR03", 2}, ... }
*/
Static Function AjustaPerg(cPerg, aPars)

	Local aAnt := {}
	Local nI   := 0

	// Carrega os valores atuais da pergunta
	Pergunte(cPerg, .F.)

	For nI := 1 To Len(aPars)
		aAdd(aAnt, {aPars[nI][1], &(aPars[nI][1])})
		SetMVValue(cPerg, aPars[nI][1], aPars[nI][2])
	Next nI

Return aAnt
