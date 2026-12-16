#Include 'Protheus.ch'
#Include 'Topconn.ch'

/***********************************************************************
Autor: Nicolas B Fernandes
Data: 09/12/2026
Uso: Glovis
Tipo: Job / Atualizações
Rotina: Financeiro
Função: GLHSAP02
Info: Envia os lançamentos contábeis (CT2) de títulos a receber (SE1)
      e a pagar (SE2) DIRETO para a API do SAP (Interface 07 - Posted
      Docs, IF_GBL_TOTVS_ERPFI_0001) e registra cada linha enviada,
      com o retorno, na tabela ZZJ (Envios SAP).
      Substitui os antigos GLHSAP02 (leitura da CT2) e GLHSAP03
      (envio), sem usar a tabela TOTVS_IF_SAP_DOC_SEND.
      Cada envio também gera um log na ZZL (evento 01 - API Doc Send).
************************************************************************/

/*
+-------------------        GLHSAP02      -------------------------+
| Como funciona:                                                     |
|  1) Lê a CT2 do período (rastreio CV3 -> SE1 / SE2 / SE5), com a   |
|     mesma regra do antigo GLHSAP02: uma linha de débito (DC=1) e uma de   |
|     crédito (DC=2) por lançamento.                                 |
|     IFNUM = 'TOT' + Filial + Data + Lote + SubLote + Documento.    |
|     IFITM = BUZEI = ITEM = sequência (001, 002...) no IFNUM.       |
|  2) Pula o documento (IFNUM) que já está na ZZJ com status 1       |
|     (enviado). Documento com erro (status 2) é enviado de novo.    |
|  3) Monta o JSON de cada documento (regra da planilha Converting   |
|     Rule, igual ao antigo GLHSAP03) e faz um POST por IFNUM.              |
|  4) Grava cada linha na ZZJ com o retorno (grava em cima se já     |
|     existir) e o log do envio na ZZL.                              |
|                                                                    |
| Período:                                                           |
|  - Pelo menu: pergunta Data de / Data até.                         |
|  - Pelo Schedule (job): últimos MV_XSAPDIA dias (padrão 30).      |
|                                                                    |
| Parâmetros (SX6) - se não existirem, usa o valor padrão:          |
|  MV_XSAPURL - URL base da API                                      |
|  MV_XSAPPTH - caminho (path) do serviço                            |
|  MV_XSAPUSR - usuário da API (Basic Auth)                          |
|  MV_XSAPPSW - senha da API (Basic Auth) - obrigatório, sem padrão  |
|  MV_XSAPDIA - dias para trás que o job lê da CT2 (padrão 30)      |
|  MV_XSAPTIP - tipo que o job envia: PAY, REC, FT ou ALL (padrão  |
|               ALL = todos)                                         |
|                                                                    |
| Filtro de tipo (tela e job):                                       |
|  PAY = Contas a Pagar   (SE2, sem as faturas)                      |
|  REC = Contas a Receber (SE1, sem as faturas)                      |
|  FT  = Faturas          (SE1 e SE2 com tipo FT)                    |
|  ALL = Todos                                                       |
|                                                                    |
| Faturas (título tipo FT) - um item por CTe:                        |
|  Hoje só a BAIXA da fatura é contabilizada (LP 520 no receber).   |
|  A linha do banco vai inteira; a linha do cliente/fornecedor é    |
|  quebrada em um item por CTe (receber: crédito / pagar: débito),  |
|  com KNDNR, WWVDR, WWPOD e WWPOA do CTe. O valor da linha é        |
|  rateado pelo valor de cada CTe (baixa parcial também fecha).     |
|  Receber: CTes da DT6. Pagar: títulos da fatura -> SF1 -> DT6.    |
|  Documento com mais de 999 itens não é enviado (IFITM 3 dígitos). |
+--------------------------------------------------------------------+
*/

#Define RET_OK    "S"                 // valor de E_RETURN que a API devolve quando deu certo
#Define TIPO_FAT  "FT"                // tipo de título da fatura (E1_TIPO / E2_TIPO)
#Define DC_QB_REC "2"                 // fatura a receber: quebra a linha de crédito (cliente)
#Define DC_QB_PAY "1"                 // fatura a pagar: quebra a linha de débito (fornecedor)
#Define TAM_ITM   3                   // tamanho do IFITM / BUZEI / ITEM
#Define MAX_ITM   999                 // máximo de itens por documento (3 dígitos)

// Tabela de de-para (Code Map) - mesma do antigo GLHSAP03
#Define MAP_BANCO "PROTHEUS_SAP_EAI"
#Define MAP_TAB   "TOTVS_IF_RC_CODE_MAPP"
#Define MAP_TIPO  "CDTYP"             // tipo do de-para: CC, GL, CU, SU (16/12: nomes reais das colunas)
#Define MAP_TOTVS "TCODE"             // código no Protheus
#Define MAP_SAP   "SCODE"             // código no SAP (gravado sem os zeros da frente)
#Define MAP_TAMZR 10                  // GL e CC no SAP têm 10 posições: completa com zeros à esquerda

// Valores fixos da planilha
#Define FIX_TASK  "1"                 // 1 = Simulation
#Define FIX_BUKRS "BR10"              // Company Code
#Define FIX_BLART "FT"                // Document Type
#Define FIX_WAERS "BRL"               // Currency Key

/*
GLHSAP02 - pelo menu (pergunta o período) ou pelo Schedule (job)
*/
User Function GLHSAP02(aParam)

	Local cEmpresa   := "01"     // Empresa (usado se não vier do Schedule)
	Local cFilialEmp := "01"     // Filial  (usado se não vier do Schedule)
	Local lAbriuAmb  := .F.
	Local lJob       := .F.
	Local aPergs     := {}
	Local aRet       := {}
	Local dDataDe    := CtoD("")
	Local dDataAte   := CtoD("")
	Local cResumo    := ""
	Local aFiltro    := {"", "ALL", "", ""}   // filial, tipo (PAY/REC/FT/ALL), prefixo, número
	Local aTipos     := {"PAY=Contas a Pagar", "REC=Contas a Receber", "FT=Faturas", "ALL=Todos"}

	// Quando roda pelo Schedule, empresa e filial chegam no aParam
	If ValType(aParam) == "A" .And. Len(aParam) >= 2
		cEmpresa   := aParam[1]
		cFilialEmp := aParam[2]
	EndIf

	// Só abre o ambiente se ainda não estiver aberto
	If Select("SX2") == 0
		RpcSetType(3)
		RpcSetEnv(cEmpresa, cFilialEmp)
		lAbriuAmb := .T.
	EndIf

	// Job = sem tela (Schedule). Pelo SmartClient direto ou pelo menu, pergunta o período
	lJob := IsBlind()

	// Período: no job, últimos N dias; no menu, pergunta
	If lJob
		dDataAte := Date()
		dDataDe  := Date() - SuperGetMV("MV_XSAPDIA", .F., 30)
		aFiltro[2] := Upper(AllTrim(SuperGetMV("MV_XSAPTIP", .F., "ALL")))
		If AScan({"PAY", "REC", "FT", "ALL"}, {|x| x == aFiltro[2]}) == 0
			ConOut("[GLHSAP02] MV_XSAPTIP inválido (" + aFiltro[2] + "). Usando ALL (todos).")
			aFiltro[2] := "ALL"
		EndIf
	Else
		aAdd(aPergs, {1, "Data de" , FirstDate(Date()), "", "", "", "", 50, .T.})
		aAdd(aPergs, {1, "Data ate", LastDate(Date()) , "", "", "", "", 50, .T.})
		// Filtros opcionais: em branco = todos
		aAdd(aPergs, {1, "Filial"            , Space(TamSX3("CT2_FILIAL")[1]), "@!", "", "", "", 30, .F.})
		aAdd(aPergs, {2, "Tipo"              , 4, aTipos, 80, "", .T.})   // 4 = Todos
		aAdd(aPergs, {1, "Prefixo do titulo" , Space(TamSX3("E2_PREFIXO")[1]), "@!", "", "", "", 30, .F.})
		aAdd(aPergs, {1, "Numero do titulo"  , Space(TamSX3("E2_NUM")[1])    , "@!", "", "", "", 60, .F.})

		If !ParamBox(aPergs, "Envio de lançamentos para o SAP", @aRet)
			Return
		EndIf

		dDataDe  := aRet[1]
		dDataAte := aRet[2]

		If dDataAte < dDataDe
			MsgStop("A 'Data ate' não pode ser menor que a 'Data de'.", "GLHSAP02")
			Return
		EndIf

		aFiltro := {AllTrim(aRet[3]), TipoCombo(aRet[4], aTipos), AllTrim(aRet[5]), AllTrim(aRet[6])}
	EndIf

	// Impede que duas execuções rodem ao mesmo tempo
	If !LockByName("GLHSAP02", .F., .F.)
		ConOut("[GLHSAP02] Já existe uma execução em andamento. Saindo.")
		If !lJob
			MsgStop("A rotina já está sendo executada. Tente novamente em instantes.", "GLHSAP02")
		EndIf
	Else
		If lJob
			cResumo := Processa02(dDataDe, dDataAte, aFiltro)
		Else
			FWMsgRun(, {|| cResumo := Processa02(dDataDe, dDataAte, aFiltro)}, "GLHSAP02", "Enviando lançamentos para o SAP...")
			MsgInfo(cResumo, "GLHSAP02")
		EndIf
		UnLockByName("GLHSAP02", .F., .F.)
	EndIf

	If lAbriuAmb
		RpcClearEnv()
	EndIf

Return

/*
Processa02 - lê a CT2, envia um documento (IFNUM) por vez e grava a ZZJ
Retorno: texto com o resumo
*/
Static Function Processa02(dDataDe, dDataAte, aFiltro)

	Local cAlias  := GetNextAlias()
	Local cQry    := ""
	Local cIfNum  := ""
	Local cMsg    := ""
	Local aItens  := {}
	Local aLinhas := {}
	Local nDocs   := 0
	Local nOk     := 0
	Local nErro   := 0
	Local lOk     := .F.
	Local oMapa   := JsonObject():New()   // guarda os de-para já lidos (cache)
	Local cResumo := ""
	Local oItem   := Nil
	Local oNovo   := Nil
	Local aZZJ    := {}
	Local aCtes   := {}
	Local aValores:= {}
	Local aBase   := {}   // por item do JSON: { dados da ZZJ, valor do item }
	Local aOrig   := {}   // por linha da CT2 (sem quebra): { dados da ZZJ, valor }
	Local cIfItm  := ""
	Local nI      := 0

	ConOut("[GLHSAP02] Início: " + DtoC(Date()) + " " + Time() + ;
	       " - CT2 de " + DtoC(dDataDe) + " até " + DtoC(dDataAte))

	// Confere se a tabela de de-para existe com as colunas esperadas
	oMapa["__OK"] := MapaPronto()
	If !oMapa["__OK"]
		ConOut("[GLHSAP02] ATENCAO: tabela " + MAP_TAB + " não encontrada. Os códigos vão sem de-para.")
	EndIf

	// Abre a ZZJ pelo Protheus antes da query: na primeira vez, isso cria a tabela física
	DbSelectArea("ZZJ")

	cQry := QryCT2(dDataDe, dDataAte, aFiltro)

	DbUseArea(.T., "TOPCONN", TcGenQry(,, cQry), cAlias, .F., .T.)

	// As linhas vêm ordenadas por IFNUM + IFITM: junta as do mesmo documento
	While !(cAlias)->(Eof())

		cIfNum  := Col(cAlias, "IFNUM")
		aItens  := {}
		aLinhas := {}
		aBase   := {}
		aOrig   := {}

		While !(cAlias)->(Eof()) .And. Col(cAlias, "IFNUM") == cIfNum

			// Item do JSON (regra da planilha)
			oItem := MontaItem(cAlias, oMapa)

			// O que vai para a ZZJ
			// CT2_KEY só com RTrim: a chave começa pela filial, que pode vir em branco
			aZZJ := { ;
				Col(cAlias, "TYPE")            , ;   // [1] REC / PAY
				Col(cAlias, "DC")              , ;   // [2] 1 = débito / 2 = crédito
				RTrim((cAlias)->CT2_KEY)       , ;   // [3] chave do título
				Col(cAlias, "RECCT2")          , ;   // [4] RECNO da CT2
				StoD(Col(cAlias, "DATA"))        ;   // [5] data do lançamento
			}
			aAdd(aOrig, {aZZJ, Val(Col(cAlias, "VALOR"))})

			// Fatura: a linha do cliente/fornecedor vira um item por CTe
			aCtes    := {}
			aValores := {}
			If QuebraFat(cAlias)
				aCtes    := CtesFatura(Col(cAlias, "TYPE"), Val(Col(cAlias, "TITREC")))
				aValores := Rateio(Val(Col(cAlias, "VALOR")), aCtes)
			EndIf

			If Len(aValores) > 0
				For nI := 1 To Len(aCtes)
					oNovo := JsonObject():New()
					oNovo:FromJson(oItem:ToJson())   // cópia do item da linha
					ItemCte(oNovo, aCtes[nI], aValores[nI])
					aAdd(aItens, oNovo)
					aAdd(aBase, {aZZJ, aValores[nI]})
				Next nI
			Else
				aAdd(aItens, oItem)
				aAdd(aBase, {aZZJ, Val(Col(cAlias, "VALOR"))})
			EndIf

			(cAlias)->(DbSkip())
		EndDo

		nDocs++
		cMsg := ""

		If Len(aItens) > MAX_ITM
			// IFITM tem 3 dígitos: não dá para numerar. Grava o erro nas linhas da CT2
			lOk  := .F.
			cMsg := "Documento com " + cValToChar(Len(aItens)) + " itens (CTes). Passa do limite de " + ;
			        cValToChar(MAX_ITM) + " itens do IFITM. Nao enviado."
			ConOut("[GLHSAP02] " + cIfNum + " - " + cMsg)
			GravaLog(cIfNum, .F., cMsg, "", "")
			For nI := 1 To Len(aOrig)
				aAdd(aLinhas, MontaZZJ(StrZero(nI, TAM_ITM), aOrig[nI]))
			Next nI
		Else
			// Numera os itens de novo (a quebra por CTe muda a quantidade)
			For nI := 1 To Len(aItens)
				cIfItm := StrZero(nI, TAM_ITM)
				aItens[nI]["IFITM"] := cIfItm
				aItens[nI]["BUZEI"] := cIfItm
				aItens[nI]["ITEM"]  := cIfItm
				aAdd(aLinhas, MontaZZJ(cIfItm, aBase[nI]))
			Next nI

			lOk := EnviaDoc(cIfNum, aItens, @cMsg)
		EndIf

		GravaZZJ(cIfNum, aLinhas, lOk, cMsg)

		If lOk
			nOk++
		Else
			nErro++
		EndIf

	EndDo

	(cAlias)->(DbCloseArea())

	cResumo := "Documentos: " + cValToChar(nDocs) + ;
	           " - Enviados: " + cValToChar(nOk) + ;
	           " - Com erro: " + cValToChar(nErro)

	ConOut("[GLHSAP02] Fim: " + DtoC(Date()) + " " + Time() + " - " + cResumo)

Return cResumo

/*
TipoCombo - devolve o código (PAY, REC, FT ou ALL) escolhido no combo do ParamBox.
O ParamBox devolve o número da opção se o usuário não mexeu no combo,
ou o texto da opção ("PAY=Contas a Pagar") se mexeu. Trata os dois casos.
*/
Static Function TipoCombo(xValor, aTipos)

	Local cTexto := ""

	If ValType(xValor) == "N"
		If xValor >= 1 .And. xValor <= Len(aTipos)
			cTexto := aTipos[xValor]
		EndIf
	ElseIf ValType(xValor) == "C"
		cTexto := xValor
	EndIf

	If "=" $ cTexto
		cTexto := Left(cTexto, At("=", cTexto) - 1)
	EndIf

	cTexto := Upper(AllTrim(cTexto))

	If AScan({"PAY", "REC", "FT", "ALL"}, {|x| x == cTexto}) == 0
		cTexto := "ALL"
	EndIf

Return cTexto

/*
QryCT2 - lançamentos da CT2 ligados a SE1 / SE2 (inclusão e baixa)
Filtro de tipo (aFiltro[2]) - mesma divisão das queries do repositório
(SQL\API_SAP_PAGAR.sql e SQL\API_SAP_RECEBER.sql):
  PAY = a pagar sem fatura / REC = a receber sem fatura
  FT  = só faturas (tipo FT, a pagar e a receber) / ALL = todos
Mesma regra do antigo GLHSAP02, mas só lê (sem INSERT) e pula o documento
que já está na ZZJ como enviado (status 1).
Tudo sai como texto: datas AAAAMMDD, valor com ponto decimal.
*/
Static Function QryCT2(dDataDe, dDataAte, aFiltro)

	Local cQry    := ""
	// Prefixo dos títulos que nasceram no SAP (criados pelo GLHSAP03): não voltam para o SAP
	Local cPrefSap := AllTrim(SuperGetMV("MV_XAPRPRF", .F., "SAP"))

	// Filtros da tela (filial, tipo, prefixo, número). No job vem vazio = todos
	Default aFiltro := {"", "ALL", "", ""}

	// ---------- Rastreamento contábil CT2 -> origem ----------
	cQry := "WITH RASTRO AS ( " + CRLF
	cQry += "  SELECT " + CRLF
	cQry += "    CT2REC = TRY_CAST(LTRIM(RTRIM(CV3.CV3_RECDES)) AS INT), " + CRLF
	cQry += "    TABORI = CV3.CV3_TABORI, " + CRLF
	cQry += "    RECORI = TRY_CAST(LTRIM(RTRIM(CV3.CV3_RECORI)) AS INT) " + CRLF
	cQry += "  FROM " + RetSqlName("CV3") + " CV3 " + CRLF
	cQry += "  WHERE CV3.D_E_L_E_T_ = ' ' " + CRLF
	cQry += "    AND CV3.CV3_TABORI IN ('SE1', 'SE2', 'SE5') " + CRLF
	cQry += "    AND LTRIM(RTRIM(CV3.CV3_RECDES)) <> '' " + CRLF
	cQry += "), " + CRLF

	// ---------- Títulos (inclusão e baixa) ----------
	cQry += "TITULOS AS ( " + CRLF
	// Inclusão de título a receber
	cQry += "  SELECT R.CT2REC, TIPO = 'REC', SE1REC = R.RECORI, SE2REC = CAST(NULL AS INT) " + CRLF
	cQry += "  FROM RASTRO R " + CRLF
	cQry += "  WHERE R.TABORI = 'SE1' " + CRLF
	cQry += "  UNION ALL " + CRLF
	// Inclusão de título a pagar
	cQry += "  SELECT R.CT2REC, 'PAY', NULL, R.RECORI " + CRLF
	cQry += "  FROM RASTRO R " + CRLF
	cQry += "  WHERE R.TABORI = 'SE2' " + CRLF
	cQry += "  UNION ALL " + CRLF
	// Baixas a receber (contabilizadas pela SE5)
	cQry += "  SELECT R.CT2REC, 'REC', SE1.R_E_C_N_O_, NULL " + CRLF
	cQry += "  FROM RASTRO R " + CRLF
	cQry += "  INNER JOIN " + RetSqlName("SE5") + " SE5 ON SE5.R_E_C_N_O_ = R.RECORI AND SE5.D_E_L_E_T_ = ' ' " + CRLF
	cQry += "  INNER JOIN " + RetSqlName("SE1") + " SE1 ON SE1.D_E_L_E_T_ = ' ' " + CRLF
	cQry += "         AND SE1.E1_FILIAL  = SE5.E5_FILIAL " + CRLF
	cQry += "         AND SE1.E1_PREFIXO = SE5.E5_PREFIXO " + CRLF
	cQry += "         AND SE1.E1_NUM     = SE5.E5_NUMERO " + CRLF
	cQry += "         AND SE1.E1_PARCELA = SE5.E5_PARCELA " + CRLF
	cQry += "         AND SE1.E1_TIPO    = SE5.E5_TIPO " + CRLF
	cQry += "         AND SE1.E1_CLIENTE = SE5.E5_CLIFOR " + CRLF
	cQry += "         AND SE1.E1_LOJA    = SE5.E5_LOJA " + CRLF
	cQry += "  WHERE R.TABORI = 'SE5' " + CRLF
	cQry += "    AND SE5.E5_RECPAG = 'R' " + CRLF
	cQry += "  UNION ALL " + CRLF
	// Baixas a pagar (contabilizadas pela SE5)
	cQry += "  SELECT R.CT2REC, 'PAY', NULL, SE2.R_E_C_N_O_ " + CRLF
	cQry += "  FROM RASTRO R " + CRLF
	cQry += "  INNER JOIN " + RetSqlName("SE5") + " SE5 ON SE5.R_E_C_N_O_ = R.RECORI AND SE5.D_E_L_E_T_ = ' ' " + CRLF
	cQry += "  INNER JOIN " + RetSqlName("SE2") + " SE2 ON SE2.D_E_L_E_T_ = ' ' " + CRLF
	cQry += "         AND SE2.E2_FILIAL  = SE5.E5_FILIAL " + CRLF
	cQry += "         AND SE2.E2_PREFIXO = SE5.E5_PREFIXO " + CRLF
	cQry += "         AND SE2.E2_NUM     = SE5.E5_NUMERO " + CRLF
	cQry += "         AND SE2.E2_PARCELA = SE5.E5_PARCELA " + CRLF
	cQry += "         AND SE2.E2_TIPO    = SE5.E5_TIPO " + CRLF
	cQry += "         AND SE2.E2_FORNECE = SE5.E5_CLIFOR " + CRLF
	cQry += "         AND SE2.E2_LOJA    = SE5.E5_LOJA " + CRLF
	cQry += "  WHERE R.TABORI = 'SE5' " + CRLF
	cQry += "    AND SE5.E5_RECPAG = 'P' " + CRLF
	cQry += "), " + CRLF

	// ---------- Linhas distintas (débito / crédito) ----------
	cQry += "BASE AS ( " + CRLF
	cQry += "  SELECT DISTINCT " + CRLF
	cQry += "    IFNUM     = 'TOT' + CT2.CT2_FILIAL + CT2.CT2_DATA + CT2.CT2_LOTE + CT2.CT2_SBLOTE + CT2.CT2_DOC, " + CRLF
	cQry += "    FILIAL    = CT2.CT2_FILIAL, " + CRLF
	cQry += "    DATALC    = CT2.CT2_DATA, " + CRLF
	cQry += "    LOTE      = CT2.CT2_LOTE, " + CRLF
	cQry += "    SBLOTE    = CT2.CT2_SBLOTE, " + CRLF
	cQry += "    DOC       = CT2.CT2_DOC, " + CRLF
	cQry += "    ITEM      = CT2.CT2_LINHA, " + CRLF
	cQry += "    DC        = LADO.DC, " + CRLF
	cQry += "    TIPO      = T.TIPO, " + CRLF
	cQry += "    VALOR     = CAST(CT2.CT2_VALOR AS DECIMAL(16,2)), " + CRLF
	cQry += "    DEBITO    = CASE LADO.DC WHEN '1' THEN LADO.CONTA ELSE '' END, " + CRLF
	cQry += "    CREDIT    = CASE LADO.DC WHEN '2' THEN LADO.CONTA ELSE '' END, " + CRLF
	cQry += "    CCUSTO    = LADO.CCUSTO, " + CRLF
	cQry += "    HIST      = LTRIM(RTRIM(CT2.CT2_HIST)), " + CRLF
	cQry += "    MOEDA     = CASE CT2.CT2_MOEDLC WHEN '01' THEN 'BRL' ELSE CT2.CT2_MOEDLC END, " + CRLF
	cQry += "    CODBAR    = ISNULL(LTRIM(RTRIM(CASE T.TIPO WHEN 'REC' THEN SE1.E1_CODBAR ELSE SE2.E2_CODBAR END)), ''), " + CRLF
	cQry += "    CODCLI    = ISNULL(SE1.E1_CLIENTE, ''), " + CRLF
	cQry += "    ZZLOJC    = ISNULL(SE1.E1_LOJA, ''), " + CRLF
	cQry += "    CODFOR    = ISNULL(SE2.E2_FORNECE, ''), " + CRLF
	cQry += "    ZZLOJF    = ISNULL(SE2.E2_LOJA, ''), " + CRLF
	cQry += "    DUEDATE   = ISNULL(LTRIM(RTRIM(CASE T.TIPO WHEN 'REC' THEN SE1.E1_BAIXA ELSE SE2.E2_BAIXA END)), ''), " + CRLF
	cQry += "    DOCDATE   = ISNULL(LTRIM(RTRIM(CASE T.TIPO WHEN 'REC' THEN SE1.E1_EMISSAO ELSE SE2.E2_EMISSAO END)), ''), " + CRLF
	cQry += "    XFLUIGNUM = ISNULL(LTRIM(RTRIM(SE1.E1_ZZFLUIG)), ''), " + CRLF
	// Sem LTRIM: a chave começa pela filial, que pode ser em branco
	cQry += "    CT2KEY    = RTRIM(CT2.CT2_KEY), " + CRLF
	cQry += "    RECCT2    = CT2.R_E_C_N_O_, " + CRLF
	// Título ligado à linha (para quebrar a fatura por CTe)
	cQry += "    TITREC    = CASE T.TIPO WHEN 'REC' THEN SE1.R_E_C_N_O_ ELSE SE2.R_E_C_N_O_ END, " + CRLF
	cQry += "    TITTIPO   = ISNULL(CASE T.TIPO WHEN 'REC' THEN SE1.E1_TIPO ELSE SE2.E2_TIPO END, '') " + CRLF
	cQry += "  FROM TITULOS T " + CRLF
	cQry += "  INNER JOIN " + RetSqlName("CT2") + " CT2 ON CT2.R_E_C_N_O_ = T.CT2REC " + CRLF
	cQry += "         AND CT2.D_E_L_E_T_ = ' ' " + CRLF
	cQry += "         AND CT2.CT2_TPSALD = '1' " + CRLF   // saldo real
	cQry += "  CROSS APPLY ( " + CRLF
	cQry += "    VALUES " + CRLF
	cQry += "      ('1', LTRIM(RTRIM(CT2.CT2_DEBITO)), LTRIM(RTRIM(CT2.CT2_CCD))), " + CRLF
	cQry += "      ('2', LTRIM(RTRIM(CT2.CT2_CREDIT)), LTRIM(RTRIM(CT2.CT2_CCC))) " + CRLF
	cQry += "  ) AS LADO (DC, CONTA, CCUSTO) " + CRLF
	cQry += "  LEFT JOIN " + RetSqlName("SE1") + " SE1 ON SE1.R_E_C_N_O_ = T.SE1REC AND SE1.D_E_L_E_T_ = ' ' " + CRLF
	cQry += "  LEFT JOIN " + RetSqlName("SE2") + " SE2 ON SE2.R_E_C_N_O_ = T.SE2REC AND SE2.D_E_L_E_T_ = ' ' " + CRLF
	cQry += "  WHERE CT2.CT2_DATA BETWEEN '" + DtoS(dDataDe) + "' AND '" + DtoS(dDataAte) + "' " + CRLF
	cQry += "    AND LADO.CONTA <> '' " + CRLF   // descarta o lado sem conta
	// Só títulos em aberto (com saldo) - mesma regra do antigo GLHSAP02
	cQry += "    AND ( (T.TIPO = 'REC' AND SE1.E1_SALDO > 0) " + CRLF
	cQry += "       OR (T.TIPO = 'PAY' AND SE2.E2_SALDO > 0) ) " + CRLF
	// Título que veio do SAP (prefixo MV_XAPRPRF) não é enviado de volta
	cQry += "    AND ISNULL(SE1.E1_PREFIXO, '') <> '" + cPrefSap + "' " + CRLF
	cQry += "    AND ISNULL(SE2.E2_PREFIXO, '') <> '" + cPrefSap + "' " + CRLF
	// Filtros da tela (em branco = todos)
	If !Empty(aFiltro[1])
		cQry += "    AND CT2.CT2_FILIAL = '" + aFiltro[1] + "' " + CRLF
	EndIf
	// Tipo: PAY / REC sem as faturas, FT só as faturas, ALL = todos
	Do Case
		Case aFiltro[2] == "PAY"
			cQry += "    AND T.TIPO = 'PAY' " + CRLF
			cQry += "    AND SE2.E2_TIPO <> '" + TIPO_FAT + "' " + CRLF
		Case aFiltro[2] == "REC"
			cQry += "    AND T.TIPO = 'REC' " + CRLF
			cQry += "    AND SE1.E1_TIPO <> '" + TIPO_FAT + "' " + CRLF
		Case aFiltro[2] == "FT"
			cQry += "    AND ISNULL(SE1.E1_TIPO, SE2.E2_TIPO) = '" + TIPO_FAT + "' " + CRLF
	EndCase
	If !Empty(aFiltro[3])
		cQry += "    AND RTRIM(COALESCE(SE1.E1_PREFIXO, SE2.E2_PREFIXO, '')) = '" + StrTran(aFiltro[3], "'", "''") + "' " + CRLF
	EndIf
	If !Empty(aFiltro[4])
		cQry += "    AND RTRIM(COALESCE(SE1.E1_NUM, SE2.E2_NUM, '')) = '" + StrTran(aFiltro[4], "'", "''") + "' " + CRLF
	EndIf
	cQry += ") " + CRLF

	// ---------- Linhas a enviar ----------
	cQry += "SELECT " + CRLF
	cQry += "  B.IFNUM, " + CRLF
	cQry += "  IFITM     = RIGHT('000' + CAST(ROW_NUMBER() OVER (PARTITION BY B.IFNUM ORDER BY B.ITEM, B.DC, B.TIPO) AS VARCHAR(3)), 3), " + CRLF
	cQry += "  B.FILIAL, " + CRLF
	cQry += "  [DATA]    = B.DATALC, " + CRLF
	cQry += "  B.LOTE, B.SBLOTE, B.DOC, B.ITEM, B.DC, " + CRLF
	cQry += "  [TYPE]    = B.TIPO, " + CRLF
	cQry += "  VALOR     = CONVERT(VARCHAR(30), B.VALOR), " + CRLF
	cQry += "  B.DEBITO, B.CREDIT, B.CCUSTO, B.HIST, B.MOEDA, B.CODBAR, B.CODCLI, B.ZZLOJC, B.CODFOR, B.ZZLOJF, " + CRLF
	cQry += "  B.DUEDATE, B.DOCDATE, B.XFLUIGNUM, " + CRLF
	cQry += "  CT2_KEY   = B.CT2KEY, " + CRLF
	cQry += "  RECCT2    = CONVERT(VARCHAR(20), B.RECCT2), " + CRLF
	cQry += "  TITREC    = CONVERT(VARCHAR(20), B.TITREC), " + CRLF
	cQry += "  B.TITTIPO " + CRLF
	cQry += "FROM BASE B " + CRLF
	// Documento já enviado com sucesso (ZZJ status 1) não vai de novo
	cQry += "WHERE NOT EXISTS ( " + CRLF
	cQry += "  SELECT 1 FROM " + RetSqlName("ZZJ") + " ZZJ " + CRLF
	cQry += "  WHERE ZZJ.ZZJ_FILIAL = '" + xFilial("ZZJ") + "' " + CRLF
	cQry += "    AND ZZJ.ZZJ_IFNUM  = B.IFNUM " + CRLF
	cQry += "    AND ZZJ.ZZJ_STATUS = '1' " + CRLF
	cQry += "    AND ZZJ.D_E_L_E_T_ = ' ' " + CRLF
	cQry += ") " + CRLF
	cQry += "ORDER BY B.IFNUM, IFITM "

Return cQry

/*
EnviaDoc - monta o JSON de UM documento (IFNUM), faz o POST
e grava o log na ZZL
cMsg (por referência) - mensagem de retorno, para a ZZJ
Retorno: .T. enviado com sucesso / .F. erro
*/
Static Function EnviaDoc(cIfNum, aItens, cMsg)

	Local cUrl      := AllTrim(SuperGetMV("MV_XSAPURL", .F., "https://10.120.20.28:15543"))
	Local cPath     := AllTrim(SuperGetMV("MV_XSAPPTH", .F., "/gbl/v1/totvs/doc_send"))
	Local cUsuario  := AllTrim(SuperGetMV("MV_XSAPUSR", .F., "TOTVS_API"))
	Local cSenha    := AllTrim(SuperGetMV("MV_XSAPPSW", .F., ""))   // sem padrão: senha só no parâmetro
	Local oBody     := JsonObject():New()
	Local oResp     := JsonObject():New()
	Local oRest     := Nil
	Local aHeader   := {}
	Local cBody     := ""
	Local cResp     := ""
	Local cResult   := ""
	Local cHttp     := ""
	Local cErroPost := ""
	Local lPost     := .F.
	Local lRet      := .F.

	cMsg := ""

	oBody["T_DATA"] := aItens
	cBody := EncodeUTF8(oBody:ToJson())

	// >>> BREAKPOINT: confira o cBody (JSON que vai para a API)
	ConOut("[GLHSAP02] " + cIfNum + " - linhas: " + cValToChar(Len(aItens)) + " - JSON: " + Left(cBody, 1000))

	// Sem senha não tem como chamar a API
	If Empty(cSenha)
		cMsg := "Parametro MV_XSAPPSW (senha da API) nao configurado."
		ConOut("[GLHSAP02] " + cIfNum + " - " + cMsg)
		GravaLog(cIfNum, .F., cMsg, cBody, "")
		Return .F.
	EndIf

	// ---------- POST na API ----------
	aAdd(aHeader, "Content-Type: application/json; charset=utf-8")
	aAdd(aHeader, "Accept: application/json")
	aAdd(aHeader, "Authorization: Basic " + Encode64(cUsuario + ":" + cSenha))

	oRest := FWRest():New(cUrl)
	oRest:SetPath(cPath)
	oRest:SetPostParams(cBody)

	lPost     := oRest:Post(aHeader)
	cResp     := oRest:GetResult()
	cErroPost := oRest:GetLastError()
	cHttp     := cValToChar(oRest:GetHTTPCode())

	If ValType(cResp) <> "C"
		cResp := ""
	EndIf
	If ValType(cErroPost) <> "C"
		cErroPost := ""
	EndIf

	// >>> BREAKPOINT: confira lPost, cHttp, cResp e cErroPost
	ConOut("[GLHSAP02] " + cIfNum + " - POST: " + IIf(lPost, "OK", "FALHOU") + " - HTTP: " + cHttp + ;
	       " - resposta: " + IIf(Empty(cResp), "(vazia)", Left(cResp, 500)))

	// ---------- Lê o retorno { "E_RETURN": "", "E_MESSAGE": "" } ----------
	If !Empty(cResp) .And. ValType(oResp:FromJson(cResp)) == "U"
		cResult := oResp["E_RETURN"]
		If ValType(cResult) <> "C"
			cResult := oResp["E_RESULT"]
		EndIf
		cMsg := oResp["E_MESSAGE"]
	EndIf

	If ValType(cResult) <> "C"
		cResult := ""
	EndIf
	If ValType(cMsg) <> "C"
		cMsg := ""
	EndIf
	cMsg := DecodeUTF8Safe(cMsg)

	// ---------- Decide se deu certo ----------
	If !lPost .And. Empty(cResult)
		// Falha de comunicação (sem resposta válida da API)
		cMsg := "Falha no POST (HTTP " + cHttp + "): " + cErroPost
		lRet := .F.
	ElseIf Upper(AllTrim(cResult)) == RET_OK
		lRet := .T.
		If Empty(cMsg)
			cMsg := "Enviado com sucesso"
		EndIf
	Else
		lRet := .F.
		cMsg := "HTTP " + cHttp + " - E_RETURN: " + IIf(Empty(cResult), "(vazio)", cResult) + ;
		        IIf(Empty(cMsg), "", " - " + cMsg)
	EndIf

	ConOut("[GLHSAP02] " + cIfNum + " - resultado: " + IIf(lRet, "SUCESSO", "ERRO") + " - " + cMsg)

	// ---------- Log na ZZL ----------
	GravaLog(cIfNum, lRet, cMsg, cBody, IIf(Empty(cResp), cErroPost, DecodeUTF8Safe(cResp)))

Return lRet

/*
GravaZZJ - grava (ou atualiza) cada linha do documento na ZZJ
aLinhas: { {IFITM, TYPE, DC, CT2_KEY, RECCT2, DATA, VALOR}, ... }
*/
Static Function GravaZZJ(cIfNum, aLinhas, lOk, cMsg)

	Local aArea   := GetArea()
	Local cFilZZJ := xFilial("ZZJ")
	Local nTamNum := TamSX3("ZZJ_IFNUM")[1]
	Local nTamItm := TamSX3("ZZJ_IFITM")[1]
	Local nTamKey := TamSX3("ZZJ_CT2KEY")[1]
	Local nTamMsg := TamSX3("ZZJ_MSG")[1]
	Local nTamRec := TamSX3("ZZJ_RECCT2")[1]
	Local lNovo   := .F.
	Local nI      := 0

	cMsg := Left(StrTran(AllTrim(cMsg), CRLF, " "), nTamMsg)

	DbSelectArea("ZZJ")
	ZZJ->(DbSetOrder(1))   // ZZJ_FILIAL + ZZJ_IFNUM + ZZJ_IFITM

	For nI := 1 To Len(aLinhas)

		lNovo := !ZZJ->(DbSeek(cFilZZJ + PadR(cIfNum, nTamNum) + PadR(aLinhas[nI][1], nTamItm)))

		RecLock("ZZJ", lNovo)
			If lNovo
				ZZJ->ZZJ_FILIAL := cFilZZJ
				ZZJ->ZZJ_IFNUM  := cIfNum
				ZZJ->ZZJ_IFITM  := aLinhas[nI][1]
			EndIf
			ZZJ->ZZJ_TYPE   := aLinhas[nI][2]
			ZZJ->ZZJ_DC     := aLinhas[nI][3]
			ZZJ->ZZJ_CT2KEY := Left(aLinhas[nI][4], nTamKey)
			ZZJ->ZZJ_RECCT2 := Left(aLinhas[nI][5], nTamRec)
			ZZJ->ZZJ_DATACT := aLinhas[nI][6]
			ZZJ->ZZJ_VALOR  := aLinhas[nI][7]
			ZZJ->ZZJ_STATUS := IIf(lOk, "1", "2")
			ZZJ->ZZJ_MSG    := cMsg
			ZZJ->ZZJ_DATA   := Date()
			ZZJ->ZZJ_HORA   := Time()
		ZZJ->(MsUnlock())

	Next nI

	RestArea(aArea)

Return

/*
MontaItem - monta UM item do T_DATA a partir de uma linha da query,
seguindo a planilha Converting Rule (aba TOTVS-SAP), na mesma ordem.
Igual ao antigo GLHSAP03.
*/
Static Function MontaItem(cAlias, oMapa)

	Local oItem    := JsonObject():New()
	Local cDC      := Col(cAlias, "DC")          // 1 = débito / 2 = crédito
	Local cIfItm   := Left(Col(cAlias, "IFITM"), 3)  // 001, 002... (IFITM = BUZEI = ITEM, como no payload validado)
	Local cData    := Col(cAlias, "DATA")        // AAAAMMDD (CT2_DATA)
	Local cHist    := Col(cAlias, "HIST")
	Local cKey     := Col(cAlias, "CT2_KEY")
	Local cCodCli  := Col(cAlias, "CODCLI")
	Local cCodFor  := Col(cAlias, "CODFOR")
	Local cConta   := ""
	Local cShkzg   := ""
	Local cKoart   := ""
	Local cPartner := ""
	Local cCCSap   := ""

	// SHKZG: débito = 'S' / crédito = 'H'
	cShkzg := IIf(cDC == "1", "S", "H")

	// Conta da linha: débito ou crédito, conforme o lado
	cConta := IIf(cDC == "1", Col(cAlias, "DEBITO"), Col(cAlias, "CREDIT"))

	// KOART e PARTNER: fornecedor -> 'K' (de-para SU)
	//                  cliente    -> 'D' (de-para CU)
	//                  outros     -> 'S' (sem parceiro)
	If !Empty(cCodFor)
		cKoart   := "K"
		cPartner := BuscaMapa(oMapa, "SU", cCodFor)
	ElseIf !Empty(cCodCli)
		cKoart   := "D"
		cPartner := BuscaMapa(oMapa, "CU", cCodCli)
	Else
		cKoart   := "S"
	EndIf

	// Centro de custo no SAP (de-para CC) - usado no FISTL e no KOSTL
	cCCSap := BuscaMapa(oMapa, "CC", Col(cAlias, "CCUSTO"))

	// ---------------- I/F ----------------
	oItem["IFNUM"]     := Col(cAlias, "IFNUM")
	oItem["IFITM"]     := cIfItm
	oItem["TASK"]      := FIX_TASK

	// ---------------- SAP ----------------
	oItem["BUKRS"]     := FIX_BUKRS
	oItem["BELNR"]     := ""
	oItem["GJAHR"]     := ""
	oItem["BUZEI"]     := cIfItm                                // igual ao IFITM
	oItem["BLART"]     := FIX_BLART
	oItem["BLDAT"]     := Col(cAlias, "DOCDATE")                // E1/E2_EMISSAO
	oItem["BUDAT"]     := cData                                 // CT2_DATA
	oItem["MONAT"]     := SubStr(cData, 5, 2)                   // mês do CT2_DATA
	oItem["CPUDT"]     := ""
	oItem["CPUTM"]     := ""
	oItem["XBLNR"]     := Left(cKey, 16)                        // CT2_KEY
	oItem["BKTXT"]     := Left(cHist, 25)                       // CT2_HIST
	oItem["WAERS"]     := FIX_WAERS
	oItem["USERNAME"]  := ""
	oItem["BRNCH"]     := Left(Col(cAlias, "FILIAL"), 4)        // CT2_FILIAL
	oItem["BSCHL"]     := ChaveLanc(cKoart, cShkzg)             // KOART + SHKZG
	oItem["SHKZG"]     := cShkzg
	oItem["FISTL"]     := Left(cCCSap, 10)                      // de-para CC
	oItem["MWSKZ"]     := ""
	oItem["DMBTR"]     := Col(cAlias, "VALOR")                  // CT2_VALOR
	oItem["WRBTR"]     := Col(cAlias, "VALOR")                  // CT2_VALOR
	oItem["ZUONR"]     := Left(cKey, 18)                        // CT2_KEY
	oItem["SGTXT"]     := Left(cHist, 50)                       // CT2_HIST
	oItem["KOSTL"]     := Left(cCCSap, 10)                      // de-para CC
	oItem["PRCTR"]     := ""
	oItem["KOART"]     := cKoart
	oItem["HKONT"]     := Left(BuscaMapa(oMapa, "GL", cConta), 10)   // de-para GL
	oItem["PARTNER"]   := Left(cPartner, 10)                    // de-para SU / CU
	oItem["ANLN1"]     := ""
	oItem["ZFBDT"]     := Col(cAlias, "DUEDATE")                // se tiver vencimento
	oItem["ZTERM"]     := ""
	oItem["ZBD1T"]     := ""
	oItem["ZLSCH"]     := IIf(Empty(Col(cAlias, "CODBAR")), "", "B")   // tem código de barras -> 'B'
	oItem["XREF1"]     := ""
	oItem["XREF2"]     := ""
	oItem["XREF3"]     := ""
	oItem["ZLSPR"]     := ""
	oItem["AUFNR"]     := ""
	oItem["STGRD"]     := ""                                    // só estorno
	oItem["STBUD"]     := ""                                    // só estorno
	oItem["BKTXT2"]    := ""                                    // só estorno

	// ---------------- Common Sales / COGS ----------------
	// TODO: esses campos vão vir da DE5/DT6 (CTe)
	oItem["WWSTC"]     := ""                                    // o SAP preenche
	oItem["KNDNR"]     := ""                                    // DE5_CGCDEV
	oItem["WWVDR"]     := ""                                    // DE5_ZZTRAN
	oItem["WWKOS"]     := ""                                    // Cost Center (PA)
	oItem["WWBLN"]     := ""                                    // DE5_ZZBL
	oItem["WWPOD"]     := ""                                    // DT6_CDRORI
	oItem["WWPOA"]     := ""                                    // DT6_CDRDES
	oItem["WWVIN"]     := ""                                    // DE5_ZZCHAS
	oItem["WWTRK"]     := ""                                    // DE5_ZZVEIC

	// ---------------- TOTVS ----------------
	oItem["FILIAL"]    := Col(cAlias, "FILIAL")
	oItem["DATA"]      := cData
	oItem["LOTE"]      := Col(cAlias, "LOTE")
	oItem["SBLOTE"]    := Col(cAlias, "SBLOTE")
	oItem["DOC"]       := Col(cAlias, "DOC")
	oItem["ITEM"]      := cIfItm                                // igual ao IFITM
	oItem["DC"]        := cDC                                   // 1 = débito / 2 = crédito
	oItem["TYPE"]      := Col(cAlias, "TYPE")                   // REC = receber / PAY = pagar
	oItem["VALOR"]     := Col(cAlias, "VALOR")
	oItem["VALOR_LC"]  := Col(cAlias, "VALOR")                  // valor em moeda local (igual ao VALOR)
	oItem["DEBITO"]    := Col(cAlias, "DEBITO")
	oItem["CREDIT"]    := Col(cAlias, "CREDIT")
	oItem["CCUSTO"]    := Col(cAlias, "CCUSTO")
	oItem["HIST"]      := Left(cHist, 40)
	oItem["MOEDA"]     := Col(cAlias, "MOEDA")
	oItem["CODBAR"]    := Col(cAlias, "CODBAR")
	oItem["CODCLI"]    := cCodCli
	oItem["ZZLOJC"]    := Col(cAlias, "ZZLOJC")                 // loja do cliente
	oItem["CODFOR"]    := cCodFor
	oItem["ZZLOJF"]    := Col(cAlias, "ZZLOJF")                 // loja do fornecedor
	oItem["DUEDATE"]   := Col(cAlias, "DUEDATE")
	oItem["DOCDATE"]   := Col(cAlias, "DOCDATE")
	oItem["STATUS"]    := ""
	oItem["CT2_KEY"]   := cKey
	oItem["XFLUIGNUM"] := Col(cAlias, "XFLUIGNUM")
	oItem["LASTDATE"]  := DtoS(Date())                          // data do envio (AAAAMMDD)
	oItem["LASTTIME"]  := StrTran(Time(), ":", "")              // hora do envio (HHMMSS)

Return oItem

/*
MontaZZJ - monta uma linha da ZZJ: { IFITM, TYPE, DC, CT2_KEY, RECCT2, DATA, VALOR }
aBase: { {TYPE, DC, CT2_KEY, RECCT2, DATA}, valor }
*/
Static Function MontaZZJ(cIfItm, aBase)
Return {cIfItm, aBase[1][1], aBase[1][2], aBase[1][3], aBase[1][4], aBase[1][5], aBase[2]}

/*
QuebraFat - a linha posicionada é a do cliente/fornecedor de uma fatura (tipo FT)?
  Receber: quebra a linha de crédito (baixa: D banco / C cliente)
  Pagar  : quebra a linha de débito  (baixa: D fornecedor / C banco)
*/
Static Function QuebraFat(cAlias)

	Local cTipo := Col(cAlias, "TYPE")
	Local cDC   := Col(cAlias, "DC")

	If Col(cAlias, "TITTIPO") <> TIPO_FAT .Or. Val(Col(cAlias, "TITREC")) == 0
		Return .F.
	EndIf

Return (cTipo == "REC" .And. cDC == DC_QB_REC) .Or. (cTipo == "PAY" .And. cDC == DC_QB_PAY)

/*
CtesFatura - CTes da fatura (mesma regra da SQL\API_SAP_FATURAS.sql)
cTipo : REC (fatura na SE1) ou PAY (fatura na SE2)
nRecno: RECNO da fatura
Retorno: { {valor, KNDNR, WWVDR, WWPOD, WWPOA}, ... } - vazio se não achar
  Receber: um por CTe da Glovis (DT6), valor DT6_VALFAT
  Pagar  : um por título da fatura, valor E2_VALOR, com o CTe da Glovis
           achado pelo XML do CTe da transportadora (SF1 -> CKO -> DT6)
*/
Static Function CtesFatura(cTipo, nRecno)

	Local aRet := {}
	Local cAli := GetNextAlias()
	Local cQry := ""

	If cTipo == "REC"
		cQry := "SELECT VALOR = DT6.DT6_VALFAT, " + CRLF
		cQry += "       KNDNR = DT6.DT6_CLIDEV, " + CRLF
		cQry += "       WWVDR = '', " + CRLF
		cQry += "       WWPOD = DT6.DT6_CDRORI, " + CRLF
		cQry += "       WWPOA = DT6.DT6_CDRDES " + CRLF
		cQry += "  FROM " + RetSqlName("SE1") + " SE1 " + CRLF
		cQry += " INNER JOIN " + RetSqlName("DT6") + " DT6 " + CRLF
		cQry += "         ON DT6.DT6_FILDEB = SE1.E1_FILIAL " + CRLF
		cQry += "        AND DT6.DT6_PREFIX = SE1.E1_PREFIXO " + CRLF
		cQry += "        AND DT6.DT6_NUM    = SE1.E1_NUM " + CRLF
		cQry += "        AND DT6.DT6_TIPO   = SE1.E1_TIPO " + CRLF
		cQry += "        AND DT6.DT6_CLIDEV = SE1.E1_CLIENTE " + CRLF
		cQry += "        AND DT6.DT6_LOJDEV = SE1.E1_LOJA " + CRLF
		cQry += "        AND DT6.D_E_L_E_T_ = ' ' " + CRLF
		cQry += " WHERE SE1.R_E_C_N_O_ = " + cValToChar(nRecno) + CRLF
		cQry += " ORDER BY DT6.DT6_DOC, DT6.DT6_SERIE "
	Else
		cQry := "SELECT VALOR = TIT.E2_VALOR, " + CRLF
		cQry += "       KNDNR = ISNULL(DT6.DT6_CLIDEV, ''), " + CRLF
		cQry += "       WWVDR = TIT.E2_FORNECE, " + CRLF
		cQry += "       WWPOD = ISNULL(DT6.DT6_CDRORI, ''), " + CRLF
		cQry += "       WWPOA = ISNULL(DT6.DT6_CDRDES, '') " + CRLF
		cQry += "  FROM " + RetSqlName("SE2") + " FAT " + CRLF
		cQry += " INNER JOIN " + RetSqlName("SE2") + " TIT " + CRLF
		cQry += "         ON TIT.E2_FILIAL  = FAT.E2_FILIAL " + CRLF
		cQry += "        AND TIT.E2_FATURA  = FAT.E2_NUM " + CRLF
		cQry += "        AND TIT.E2_FATPREF = FAT.E2_PREFIXO " + CRLF
		cQry += "        AND TIT.E2_FORNECE = FAT.E2_FORNECE " + CRLF
		cQry += "        AND TIT.E2_LOJA    = FAT.E2_LOJA " + CRLF
		cQry += "        AND TIT.D_E_L_E_T_ = ' ' " + CRLF
		cQry += "  LEFT JOIN " + RetSqlName("SF1") + " SF1 " + CRLF
		cQry += "         ON SF1.F1_FILIAL  = TIT.E2_FILIAL " + CRLF
		cQry += "        AND SF1.F1_DOC     = TIT.E2_NUM " + CRLF
		cQry += "        AND SF1.F1_SERIE   = TIT.E2_PREFIXO " + CRLF
		cQry += "        AND SF1.F1_FORNECE = TIT.E2_FORNECE " + CRLF
		cQry += "        AND SF1.F1_LOJA    = TIT.E2_LOJA " + CRLF
		cQry += "        AND SF1.D_E_L_E_T_ = ' ' " + CRLF
		// Um XML só por CTe (TOP 1), para não repetir o título
		cQry += " OUTER APPLY (SELECT TOP 1 CAST(CKO.CKO_XMLRET AS VARCHAR(MAX)) AS XML_TXT " + CRLF
		cQry += "                FROM " + RetSqlName("CKO") + " CKO " + CRLF
		cQry += "               WHERE CKO.CKO_CHVDOC = SF1.F1_CHVNFE " + CRLF
		cQry += "                 AND CKO.CKO_CODEDI = '214' " + CRLF
		cQry += "                 AND CKO.D_E_L_E_T_ = ' ' " + CRLF
		cQry += "               ORDER BY CKO.R_E_C_N_O_ DESC) T " + CRLF
		cQry += " OUTER APPLY (SELECT CHARINDEX('<chCTe>', T.XML_TXT, " + CRLF
		cQry += "                     NULLIF(CHARINDEX('<docAnt>', T.XML_TXT), 0)) AS POS) P " + CRLF
		cQry += " OUTER APPLY (SELECT CASE WHEN P.POS > 0 " + CRLF
		cQry += "                          THEN SUBSTRING(T.XML_TXT, P.POS + 7, 44) " + CRLF
		cQry += "                     END AS CHV) X " + CRLF
		cQry += " OUTER APPLY (SELECT TOP 1 D.DT6_CLIDEV, D.DT6_CDRORI, D.DT6_CDRDES " + CRLF
		cQry += "                FROM " + RetSqlName("DT6") + " D " + CRLF
		cQry += "               WHERE D.DT6_FILIAL = ' ' " + CRLF
		cQry += "                 AND D.DT6_DOC    = SUBSTRING(X.CHV, 26, 9) " + CRLF
		cQry += "                 AND D.DT6_SERIE  = SUBSTRING(X.CHV, 23, 3) " + CRLF
		cQry += "                 AND D.DT6_CHVCTE = X.CHV " + CRLF
		cQry += "                 AND D.D_E_L_E_T_ = ' ') DT6 " + CRLF
		cQry += " WHERE FAT.R_E_C_N_O_ = " + cValToChar(nRecno) + CRLF
		cQry += " ORDER BY TIT.E2_PREFIXO, TIT.E2_NUM, TIT.E2_PARCELA "
	EndIf

	DbUseArea(.T., "TOPCONN", TcGenQry(,, cQry), cAli, .F., .T.)

	While !(cAli)->(Eof())
		aAdd(aRet, { ;
			(cAli)->VALOR         , ;
			AllTrim((cAli)->KNDNR), ;
			AllTrim((cAli)->WWVDR), ;
			AllTrim((cAli)->WWPOD), ;
			AllTrim((cAli)->WWPOA)  ;
		})
		(cAli)->(DbSkip())
	EndDo

	(cAli)->(DbCloseArea())

Return aRet

/*
Rateio - divide o valor da linha da CT2 pelos CTes, na proporção do valor de cada um.
Se a soma dos CTes for igual ao valor da linha, cada item fica com o valor do CTe.
A diferença de centavos vai no último item, para a soma fechar.
Retorno: { valor1, valor2, ... } - vazio se não der para ratear (sem CTe ou soma zero)
*/
Static Function Rateio(nTotal, aCtes)

	Local aRet  := {}
	Local nBase := 0
	Local nSoma := 0
	Local nVal  := 0
	Local nI    := 0

	For nI := 1 To Len(aCtes)
		nBase += aCtes[nI][1]
	Next nI

	If Len(aCtes) == 0 .Or. nBase <= 0
		Return {}
	EndIf

	For nI := 1 To Len(aCtes)
		If nI == Len(aCtes)
			nVal := Round(nTotal - nSoma, 2)
		Else
			nVal := Round(nTotal * aCtes[nI][1] / nBase, 2)
		EndIf
		nSoma += nVal
		aAdd(aRet, nVal)
	Next nI

Return aRet

/*
ItemCte - ajusta a cópia do item com o valor e os dados de UM CTe
aCte: {valor, KNDNR, WWVDR, WWPOD, WWPOA}
*/
Static Function ItemCte(oItem, aCte, nValor)

	Local cValor := AllTrim(Str(nValor, 16, 2))

	oItem["DMBTR"]    := cValor
	oItem["WRBTR"]    := cValor
	oItem["VALOR"]    := cValor
	oItem["VALOR_LC"] := cValor

	oItem["KNDNR"]    := aCte[2]   // DT6_CLIDEV (devedor do frete)
	oItem["WWVDR"]    := aCte[3]   // pagar: fornecedor do título / receber: vazio
	oItem["WWPOD"]    := aCte[4]   // DT6_CDRORI (região de origem)
	oItem["WWPOA"]    := aCte[5]   // DT6_CDRDES (região de destino)

Return

/*
ChaveLanc - Posting Key (BSCHL) pela tabela da planilha
  KOART  | SHKZG = 'S' (débito) | SHKZG = 'H' (crédito)
  'S'    |        40            |        50
  'K'    |        21            |        31
  'D'    |        01            |        11
  'A'    |        70            |        75
*/
Static Function ChaveLanc(cKoart, cShkzg)

	Local cRet   := ""
	Local lDebit := (cShkzg == "S")

	Do Case
	Case cKoart == "S"
		cRet := IIf(lDebit, "40", "50")
	Case cKoart == "K"
		cRet := IIf(lDebit, "21", "31")
	Case cKoart == "D"
		cRet := IIf(lDebit, "01", "11")
	Case cKoart == "A"
		cRet := IIf(lDebit, "70", "75")
	EndCase

Return cRet

/*
MapaPronto - confere se a tabela de de-para existe
com as 3 colunas que o fonte usa (MAP_TIPO, MAP_TOTVS, MAP_SAP)
*/
Static Function MapaPronto()

	Local cQry   := ""
	Local cAlias := GetNextAlias()
	Local nQtd   := 0

	cQry := "SELECT COUNT(*) AS QTD " + ;
	        "FROM " + MAP_BANCO + ".INFORMATION_SCHEMA.COLUMNS " + ;
	        "WHERE TABLE_NAME = '" + MAP_TAB + "' " + ;
	        "  AND COLUMN_NAME IN ('" + MAP_TIPO + "', '" + MAP_TOTVS + "', '" + MAP_SAP + "') "

	DbUseArea(.T., "TOPCONN", TcGenQry(,, cQry), cAlias, .F., .T.)
	If !(cAlias)->(Eof())
		nQtd := (cAlias)->QTD
	EndIf
	(cAlias)->(DbCloseArea())

Return (nQtd == 3)

/*
BuscaMapa - devolve o código SAP de um código TOTVS (de-para)
  cTipo   : CC, GL, CU ou SU
  cCodigo : código no Protheus
Se não achar o de-para, devolve o próprio código TOTVS.
Guarda o resultado no oMapa para não ir no banco de novo.
*/
Static Function BuscaMapa(oMapa, cTipo, cCodigo)

	Local cChave := cTipo + "|" + cCodigo
	Local cRet   := ""
	Local cQry   := ""
	Local cAlias := ""

	If Empty(cCodigo)
		Return ""
	EndIf

	// Tabela de de-para não está pronta: vai o código TOTVS
	If !oMapa["__OK"]
		Return cCodigo
	EndIf

	// Já buscou esse código antes
	If ValType(oMapa[cChave]) == "C"
		Return oMapa[cChave]
	EndIf

	cAlias := GetNextAlias()
	cQry := "SELECT TOP 1 ISNULL(CAST(" + MAP_SAP + " AS VARCHAR(50)), '') AS CODSAP " + ;
	        "FROM " + MAP_BANCO + ".dbo." + MAP_TAB + " " + ;
	        "WHERE " + MAP_TIPO  + " = '" + cTipo + "' " + ;
	        "  AND LTRIM(RTRIM(" + MAP_TOTVS + ")) = '" + StrTran(cCodigo, "'", "''") + "' " + ;
	        "  AND LTRIM(RTRIM(ISNULL(" + MAP_SAP + ", ''))) <> '' "   // ignora registro sem o código SAP (ex.: cliente 000012 tem um vazio)

	DbUseArea(.T., "TOPCONN", TcGenQry(,, cQry), cAlias, .F., .T.)
	If !(cAlias)->(Eof())
		cRet := AllTrim((cAlias)->CODSAP)
	EndIf
	(cAlias)->(DbCloseArea())

	If Empty(cRet)
		ConOut("[GLHSAP02] Sem de-para " + cTipo + " para o código " + cCodigo + " - enviando o código TOTVS.")
		cRet := cCodigo
	ElseIf cTipo $ "GL|CC" .And. SoNumero(cRet) .And. Len(cRet) < MAP_TAMZR
		// A tabela guarda a conta e o centro de custo sem os zeros da frente
		// (ex.: 10213010), mas o SAP usa 10 posições (ex.: 0010213010)
		cRet := PadL(cRet, MAP_TAMZR, "0")
	EndIf

	oMapa[cChave] := cRet

Return cRet

/*
SoNumero - .T. se o texto tem só dígitos (0 a 9)
*/
Static Function SoNumero(cTexto)

	Local nI := 0

	If Empty(cTexto)
		Return .F.
	EndIf

	For nI := 1 To Len(cTexto)
		If !(SubStr(cTexto, nI, 1) $ "0123456789")
			Return .F.
		EndIf
	Next nI

Return .T.

/*
Col - lê um campo do alias como texto, sem espaços
*/
Static Function Col(cAlias, cCampo)

	Local nPos := (cAlias)->(FieldPos(cCampo))

	If nPos == 0
		Return ""
	EndIf

Return AllTrim(cValToChar((cAlias)->(FieldGet(nPos))))

/*
GravaLog - grava o log do envio na ZZL (evento 01 - API Doc Send)
O IFNUM é 'TOT' + filial + ..., então a filial vem logo depois do 'TOT'
*/
Static Function GravaLog(cIfNum, lOk, cMsg, cEnvio, cResposta)

	Local cFilOri := SubStr(cIfNum, 4, FWSizeFilial())

	U_GLH07LOG("01", IIf(lOk, "1", "2"), cMsg, "CT2", cFilOri, cIfNum, 0, ;
	           cEnvio, cResposta, "GLHSAP02")

Return

/*
DecodeUTF8Safe - a resposta vem em UTF-8; se não der para
converter, devolve o texto como veio
*/
Static Function DecodeUTF8Safe(cTexto)

	Local cRet := ""

	If ValType(cTexto) <> "C"
		Return ""
	EndIf

	cRet := DecodeUTF8(cTexto)

	If ValType(cRet) <> "C" .Or. (Empty(cRet) .And. !Empty(cTexto))
		cRet := cTexto
	EndIf

Return cRet

/*
SchedDef - permite cadastrar a rotina no Schedule do Protheus (SIGACFG)
*/
Static Function SchedDef()

	Local aParam := {}

	// Tipo "P" = Processo, sem pergunte (SX1), sem alias, sem ordem
	aParam := {"P", "PARAMDEF", "", {}, ""}

Return aParam
