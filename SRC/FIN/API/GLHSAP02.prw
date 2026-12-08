#Include 'Protheus.ch'
#Include 'Topconn.ch'

/***********************************************************************
Autor: Nicolas B Fernandes
Data: 03/12/2026
Uso: Glovis
Tipo: Atualizações
Rotina: Financeiro
Função: GLHSAP02
Info: Rotina de menu: envia os lançamentos contábeis (CT2) de títulos
      a receber (SE1) e a pagar (SE2), inclusão e baixa, para a tabela
      TOTVS_IF_SAP_DOC_SEND (banco PROTHEUS_SAP_EAI).
************************************************************************/

/*
+-------------------        GLHSAP02      -------------------------+
| Rotina de menu: envia os lancamentos contabeis (CT2) ligados a    |
| titulos a receber (SE1) e a pagar (SE2) - inclusao e baixa via    |
| SE5 - para a tabela TOTVS_IF_SAP_DOC_SEND do banco               |
| PROTHEUS_SAP_EAI. Envia so titulos em aberto (saldo > 0).        |
|                                                                    |
| Como funciona:                                                     |
|  - Pergunta o periodo (Data de / Data ate) da CT2.                |
|  - Liga CT2 -> origem pelo rastreamento contabil (CV3).           |
|  - Quebra cada lancamento em uma linha de debito (DC=1) e uma     |
|    de credito (DC=2).                                              |
|  - IFNUM = 'TOT' + Filial + Data + Lote + SubLote + Documento.    |
|  - IFITM = sequencia (001, 002...) dentro de cada IFNUM.          |
|  - Executa UM comando INSERT ... SELECT no SQL Server.            |
|  - Documento (IFNUM) que ja existe no destino nao e regravado.    |
|                                                                    |
| Requisito: os bancos PROTHEUS_SAP e PROTHEUS_SAP_EAI precisam     |
| estar na MESMA instancia do SQL Server e o usuario do DBAccess    |
| precisa ter permissao de INSERT/SELECT no PROTHEUS_SAP_EAI.       |
+--------------------------------------------------------------------+
*/

#Define TAB_DEST "PROTHEUS_SAP_EAI.dbo.TOTVS_IF_SAP_DOC_SEND"

User Function GLHSAP02()

	Local aPergs   := {}
	Local aRet     := {}
	Local dDataDe  := FirstDate(Date())
	Local dDataAte := LastDate(Date())
	Local lOk      := .F.
	Local nAntes   := 0
	Local nDepois  := 0
	Local cErro    := ""

	aAdd(aPergs, {1, "Data de" , dDataDe , "", "", "", "", 50, .T.})
	aAdd(aPergs, {1, "Data ate", dDataAte, "", "", "", "", 50, .T.})

	If !ParamBox(aPergs, "Envio de lancamentos para TOTVS_IF_SAP_DOC_SEND", @aRet)
		Return
	EndIf

	dDataDe  := aRet[1]
	dDataAte := aRet[2]

	If dDataAte < dDataDe
		MsgStop("A 'Data ate' nao pode ser menor que a 'Data de'.", "GLHSAP02")
		Return
	EndIf

	// Impede que duas pessoas rodem a rotina ao mesmo tempo
	If !LockByName("GLHSAP02", .F., .F.)
		MsgStop("A rotina ja esta sendo executada por outro usuario. Tente novamente em instantes.", "GLHSAP02")
		Return
	EndIf

	FWMsgRun(, {|| nAntes  := ContaDest(dDataDe, dDataAte), ;
	               lOk     := GravaDados(dDataDe, dDataAte, @cErro), ;
	               nDepois := ContaDest(dDataDe, dDataAte) }, ;
	         "GLHSAP02", "Gravando lancamentos no PROTHEUS_SAP_EAI...")

	UnLockByName("GLHSAP02", .F., .F.)

	If lOk
		MsgInfo("Processo concluido." + CRLF + ;
		        "Periodo: " + DtoC(dDataDe) + " a " + DtoC(dDataAte) + CRLF + ;
		        "Linhas gravadas: " + cValToChar(nDepois - nAntes), "GLHSAP02")
	Else
		MsgStop("Erro ao gravar na TOTVS_IF_SAP_DOC_SEND:" + CRLF + cErro, "GLHSAP02")
	EndIf

Return

/*
GravaDados - monta e executa o INSERT ... SELECT no destino
*/
Static Function GravaDados(dDataDe, dDataAte, cErro)

	Local cSql := ""

	// ---------- Rastreamento contabil CT2 -> origem ----------
	cSql := "WITH RASTRO AS ( " + CRLF
	cSql += "  SELECT " + CRLF
	cSql += "    CT2REC = TRY_CAST(LTRIM(RTRIM(CV3.CV3_RECDES)) AS INT), " + CRLF
	cSql += "    TABORI = CV3.CV3_TABORI, " + CRLF
	cSql += "    RECORI = TRY_CAST(LTRIM(RTRIM(CV3.CV3_RECORI)) AS INT) " + CRLF
	cSql += "  FROM " + RetSqlName("CV3") + " CV3 " + CRLF
	cSql += "  WHERE CV3.D_E_L_E_T_ = ' ' " + CRLF
	cSql += "    AND CV3.CV3_TABORI IN ('SE1', 'SE2', 'SE5') " + CRLF
	cSql += "    AND LTRIM(RTRIM(CV3.CV3_RECDES)) <> '' " + CRLF
	cSql += "), " + CRLF

	// ---------- Titulos (inclusao e baixa) ----------
	cSql += "TITULOS AS ( " + CRLF
	// Inclusao de titulo a receber
	cSql += "  SELECT R.CT2REC, TIPO = 'REC', SE1REC = R.RECORI, SE2REC = CAST(NULL AS INT) " + CRLF
	cSql += "  FROM RASTRO R " + CRLF
	cSql += "  WHERE R.TABORI = 'SE1' " + CRLF
	cSql += "  UNION ALL " + CRLF
	// Inclusao de titulo a pagar
	cSql += "  SELECT R.CT2REC, 'PAY', NULL, R.RECORI " + CRLF
	cSql += "  FROM RASTRO R " + CRLF
	cSql += "  WHERE R.TABORI = 'SE2' " + CRLF
	cSql += "  UNION ALL " + CRLF
	// Baixas a receber (contabilizadas pela SE5)
	cSql += "  SELECT R.CT2REC, 'REC', SE1.R_E_C_N_O_, NULL " + CRLF
	cSql += "  FROM RASTRO R " + CRLF
	cSql += "  INNER JOIN " + RetSqlName("SE5") + " SE5 ON SE5.R_E_C_N_O_ = R.RECORI AND SE5.D_E_L_E_T_ = ' ' " + CRLF
	cSql += "  INNER JOIN " + RetSqlName("SE1") + " SE1 ON SE1.D_E_L_E_T_ = ' ' " + CRLF
	cSql += "         AND SE1.E1_FILIAL  = SE5.E5_FILIAL " + CRLF
	cSql += "         AND SE1.E1_PREFIXO = SE5.E5_PREFIXO " + CRLF
	cSql += "         AND SE1.E1_NUM     = SE5.E5_NUMERO " + CRLF
	cSql += "         AND SE1.E1_PARCELA = SE5.E5_PARCELA " + CRLF
	cSql += "         AND SE1.E1_TIPO    = SE5.E5_TIPO " + CRLF
	cSql += "         AND SE1.E1_CLIENTE = SE5.E5_CLIFOR " + CRLF
	cSql += "         AND SE1.E1_LOJA    = SE5.E5_LOJA " + CRLF
	cSql += "  WHERE R.TABORI = 'SE5' " + CRLF
	cSql += "    AND SE5.E5_RECPAG = 'R' " + CRLF
	cSql += "  UNION ALL " + CRLF
	// Baixas a pagar (contabilizadas pela SE5)
	cSql += "  SELECT R.CT2REC, 'PAY', NULL, SE2.R_E_C_N_O_ " + CRLF
	cSql += "  FROM RASTRO R " + CRLF
	cSql += "  INNER JOIN " + RetSqlName("SE5") + " SE5 ON SE5.R_E_C_N_O_ = R.RECORI AND SE5.D_E_L_E_T_ = ' ' " + CRLF
	cSql += "  INNER JOIN " + RetSqlName("SE2") + " SE2 ON SE2.D_E_L_E_T_ = ' ' " + CRLF
	cSql += "         AND SE2.E2_FILIAL  = SE5.E5_FILIAL " + CRLF
	cSql += "         AND SE2.E2_PREFIXO = SE5.E5_PREFIXO " + CRLF
	cSql += "         AND SE2.E2_NUM     = SE5.E5_NUMERO " + CRLF
	cSql += "         AND SE2.E2_PARCELA = SE5.E5_PARCELA " + CRLF
	cSql += "         AND SE2.E2_TIPO    = SE5.E5_TIPO " + CRLF
	cSql += "         AND SE2.E2_FORNECE = SE5.E5_CLIFOR " + CRLF
	cSql += "         AND SE2.E2_LOJA    = SE5.E5_LOJA " + CRLF
	cSql += "  WHERE R.TABORI = 'SE5' " + CRLF
	cSql += "    AND SE5.E5_RECPAG = 'P' " + CRLF
	cSql += "), " + CRLF

	// ---------- Linhas distintas (debito / credito) ----------
	cSql += "BASE AS ( " + CRLF
	cSql += "  SELECT DISTINCT " + CRLF
	cSql += "    IFNUM     = 'TOT' + CT2.CT2_FILIAL + CT2.CT2_DATA + CT2.CT2_LOTE + CT2.CT2_SBLOTE + CT2.CT2_DOC, " + CRLF
	cSql += "    FILIAL    = CT2.CT2_FILIAL, " + CRLF
	cSql += "    DATA      = TRY_CONVERT(DATE, NULLIF(LTRIM(RTRIM(CT2.CT2_DATA)), ''), 112), " + CRLF
	cSql += "    LOTE      = CT2.CT2_LOTE, " + CRLF
	cSql += "    SBLOTE    = CT2.CT2_SBLOTE, " + CRLF
	cSql += "    DOC       = CT2.CT2_DOC, " + CRLF
	cSql += "    ITEM      = CT2.CT2_LINHA, " + CRLF
	cSql += "    DC        = LADO.DC, " + CRLF
	cSql += "    TYPE      = T.TIPO, " + CRLF
	cSql += "    VALOR     = CAST(CT2.CT2_VALOR AS DECIMAL(16,2)), " + CRLF
	cSql += "    DEBITO    = CASE LADO.DC WHEN '1' THEN LADO.CONTA ELSE '' END, " + CRLF
	cSql += "    CREDIT    = CASE LADO.DC WHEN '2' THEN LADO.CONTA ELSE '' END, " + CRLF
	cSql += "    CCUSTO    = LADO.CCUSTO, " + CRLF
	cSql += "    HIST      = LTRIM(RTRIM(CT2.CT2_HIST)), " + CRLF
	cSql += "    MOEDA     = CASE CT2.CT2_MOEDLC WHEN '01' THEN 'BRL' ELSE CT2.CT2_MOEDLC END, " + CRLF
	cSql += "    CODBAR    = LTRIM(RTRIM(CASE T.TIPO WHEN 'REC' THEN SE1.E1_CODBAR ELSE SE2.E2_CODBAR END)), " + CRLF
	cSql += "    CODCLI    = SE1.E1_CLIENTE, " + CRLF
	cSql += "    ZZLOJC    = SE1.E1_LOJA, " + CRLF
	cSql += "    CODFOR    = SE2.E2_FORNECE, " + CRLF
	cSql += "    ZZLOJF    = SE2.E2_LOJA, " + CRLF
	cSql += "    DUEDATE   = TRY_CONVERT(DATE, NULLIF(LTRIM(RTRIM(CASE T.TIPO WHEN 'REC' THEN SE1.E1_BAIXA ELSE SE2.E2_BAIXA END)), ''), 112), " + CRLF
	cSql += "    DOCDATE   = TRY_CONVERT(DATE, NULLIF(LTRIM(RTRIM(CASE T.TIPO WHEN 'REC' THEN SE1.E1_EMISSAO ELSE SE2.E2_EMISSAO END)), ''), 112), " + CRLF
	cSql += "    XFLUIGNUM = LTRIM(RTRIM(SE1.E1_ZZFLUIG)), " + CRLF
	cSql += "    CT2_KEY   = LTRIM(RTRIM(CT2.CT2_KEY)) " + CRLF
	cSql += "  FROM TITULOS T " + CRLF
	cSql += "  INNER JOIN " + RetSqlName("CT2") + " CT2 ON CT2.R_E_C_N_O_ = T.CT2REC " + CRLF
	cSql += "         AND CT2.D_E_L_E_T_ = ' ' " + CRLF
	cSql += "         AND CT2.CT2_TPSALD = '1' " + CRLF   // saldo real
	cSql += "  CROSS APPLY ( " + CRLF
	cSql += "    VALUES " + CRLF
	cSql += "      ('1', LTRIM(RTRIM(CT2.CT2_DEBITO)), LTRIM(RTRIM(CT2.CT2_CCD))), " + CRLF
	cSql += "      ('2', LTRIM(RTRIM(CT2.CT2_CREDIT)), LTRIM(RTRIM(CT2.CT2_CCC))) " + CRLF
	cSql += "  ) AS LADO (DC, CONTA, CCUSTO) " + CRLF
	cSql += "  LEFT JOIN " + RetSqlName("SE1") + " SE1 ON SE1.R_E_C_N_O_ = T.SE1REC AND SE1.D_E_L_E_T_ = ' ' " + CRLF
	cSql += "  LEFT JOIN " + RetSqlName("SE2") + " SE2 ON SE2.R_E_C_N_O_ = T.SE2REC AND SE2.D_E_L_E_T_ = ' ' " + CRLF
	cSql += "  WHERE CT2.CT2_DATA BETWEEN '" + DtoS(dDataDe) + "' AND '" + DtoS(dDataAte) + "' " + CRLF
	cSql += "    AND LADO.CONTA <> '' " + CRLF   // descarta o lado sem conta
	// So titulos em aberto (com saldo)
	cSql += "    AND ( (T.TIPO = 'REC' AND SE1.E1_SALDO > 0) " + CRLF
	cSql += "       OR (T.TIPO = 'PAY' AND SE2.E2_SALDO > 0) ) " + CRLF
	cSql += ") " + CRLF

	// ---------- Gravacao no destino ----------
	cSql += "INSERT INTO " + TAB_DEST + " " + CRLF
	cSql += "  (IFNUM, IFITM, FILIAL, [DATA], LOTE, SBLOTE, DOC, ITEM, DC, [TYPE], VALOR, DEBITO, CREDIT, " + CRLF
	cSql += "   CCUSTO, HIST, MOEDA, CODBAR, CODCLI, ZZLOJC, CODFOR, ZZLOJF, DUEDATE, DOCDATE, [STATUS], " + CRLF
	cSql += "   XFLUIGNUM, CT2_KEY, LASTDATE, LASTTIME) " + CRLF
	cSql += "SELECT " + CRLF
	cSql += "  B.IFNUM, " + CRLF
	cSql += "  RIGHT('000' + CAST(ROW_NUMBER() OVER (PARTITION BY B.IFNUM ORDER BY B.ITEM, B.DC, B.[TYPE]) AS VARCHAR(3)), 3), " + CRLF
	cSql += "  B.FILIAL, B.[DATA], B.LOTE, B.SBLOTE, B.DOC, B.ITEM, B.DC, B.[TYPE], B.VALOR, B.DEBITO, B.CREDIT, " + CRLF
	cSql += "  B.CCUSTO, B.HIST, B.MOEDA, B.CODBAR, B.CODCLI, B.ZZLOJC, B.CODFOR, B.ZZLOJF, B.DUEDATE, B.DOCDATE, '', " + CRLF
	cSql += "  B.XFLUIGNUM, B.CT2_KEY, " + CRLF
	cSql += "  CAST(GETDATE() AS DATE), " + CRLF
	cSql += "  REPLACE(CONVERT(VARCHAR(8), GETDATE(), 108), ':', '') " + CRLF
	cSql += "FROM BASE B " + CRLF
	// Documento ja enviado anteriormente nao e regravado
	cSql += "WHERE NOT EXISTS (SELECT 1 FROM " + TAB_DEST + " D WHERE D.IFNUM = B.IFNUM) "

	If TcSqlExec(cSql) < 0
		cErro := TcSqlError()
		ConOut("[GLHSAP02] ERRO ao gravar: " + cErro)
		Return .F.
	EndIf

Return .T.

/*
ContaDest - quantidade de linhas no destino para o periodo
(usado para mostrar quantas linhas foram gravadas)
*/
Static Function ContaDest(dDataDe, dDataAte)

	Local cQry   := ""
	Local cAlias := GetNextAlias()
	Local nQtd   := 0

	cQry := "SELECT COUNT(*) AS QTD FROM " + TAB_DEST + " " + ;
	        "WHERE [DATA] BETWEEN '" + DtoS(dDataDe) + "' AND '" + DtoS(dDataAte) + "' "

	DbUseArea(.T., "TOPCONN", TcGenQry(,, cQry), cAlias, .F., .T.)
	If !(cAlias)->(Eof())
		nQtd := (cAlias)->QTD
	EndIf
	(cAlias)->(DbCloseArea())

Return nQtd
