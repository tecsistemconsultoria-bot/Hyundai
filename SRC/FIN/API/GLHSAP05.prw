#Include 'Protheus.ch'

/***********************************************************************
Autor: Otávio Barreiro
Data: 08/12/2026
Uso: Glovis
Tipo: Atualizações
Rotina: Financeiro
Função: GLHSAP05
Info: Tela Code Mapp - mostra a tabela TOTVS_IF_RC_CODE_MAPP
      (banco PROTHEUS_SAP_EAI) em uma grade, só para consulta.
************************************************************************/

// Banco e tabela que a tela mostra
#Define BANCO_EAI  "PROTHEUS_SAP_EAI"
#Define TABELA     "TOTVS_IF_RC_CODE_MAPP"
#Define TITULO     "Code Mapp"
#Define ROTINA     "GLHSAP05"
#Define COL_DATA   "ERDAT"     // coluna da data de criação, usada no filtro de período

User Function GLHSAP05()

	Local aArea := GetArea()

	// Confere se a tabela existe antes de abrir a tela
	If TabExiste(BANCO_EAI, TABELA)
		TelaBanco(BANCO_EAI + ".dbo." + TABELA)
	EndIf

	RestArea(aArea)

Return

/*=================================================================
Autor: Otávio Barreiro
Data: 08/12/2026
Info: Lê a tabela inteira e mostra em uma grade (TWBrowse)
*==================================================================*/
Static Function TelaBanco(cTabela)

	Local aCabec    := {}
	Local aTamanhos := {}
	Local aDados    := {}
	Local aLinha    := {}
	Local aStru     := {}
	Local cAliasQry := GetNextAlias()
	Local cQuery    := ""
	Local cErro     := ""
	Local cTitulo   := ""
	Local bErroAnt  := Nil
	Local nI        := 0
	Local oDlg      := Nil
	Local oBrw      := Nil
	Local oPnlBot   := Nil
	Local oPnlTop   := Nil
	Local oSayQtd   := Nil
	Local oGetBus   := Nil
	Local oCboCol   := Nil
	Local oGetDe    := Nil
	Local oGetAte   := Nil
	Local dDe       := CtoD("")                    // filtro: data de criação (ERDAT) de
	Local dAte      := CtoD("")                    // filtro: data de criação (ERDAT) até
	Local nColDt    := 0                           // posição da coluna ERDAT na grade
	Local aTodos    := {}                          // todas as linhas lidas (a grade mostra só as filtradas)
	Local aOpcCol   := {}                          // opções do combo de coluna
	Local cColuna   := ""
	Local cBusca    := Space(100)
	Local aTamTela  := FwGetDialogSize(oMainWnd)   // tamanho da área útil da tela

	cQuery := "SELECT * FROM " + cTabela + " WITH (NOLOCK)"

	bErroAnt := ErrorBlock({|oErro| cErro := oErro:Description, Break(oErro)})

	Begin Sequence
		DbUseArea(.T., "TOPCONN", TCGenQry(, , cQuery), cAliasQry, .F., .T.)
	End Sequence

	ErrorBlock(bErroAnt)

	If !Empty(cErro) .Or. Select(cAliasQry) == 0
		MsgStop("Não foi possível ler a tabela '" + cTabela + "'." + CRLF + cErro + CRLF + TCSqlError(), ROTINA)
		Return
	EndIf

	aStru := (cAliasQry)->(DbStruct())

	For nI := 1 To Len(aStru)
		aAdd(aCabec, aStru[nI][1])
		aAdd(aTamanhos, Max(Len(aStru[nI][1]), Min(aStru[nI][3], 40)) * 4)
	Next nI

	While !(cAliasQry)->(Eof())

		aLinha := {}

		For nI := 1 To Len(aStru)
			aAdd(aLinha, AllTrim(cValToChar((cAliasQry)->(FieldGet(nI)))))
		Next nI

		aAdd(aDados, aLinha)

		(cAliasQry)->(DbSkip())

	EndDo

	(cAliasQry)->(DbCloseArea())

	cTitulo := TITULO + " - (" + AllTrim(cValToChar(Len(aDados))) + ") registro(s)"

	// Guarda todas as linhas: o filtro da tela monta o aDados a partir delas
	aTodos := aClone(aDados)

	// Combo de coluna: "Todas" ou uma coluna específica
	aAdd(aOpcCol, "Todas as colunas")
	aEval(aCabec, {|x| aAdd(aOpcCol, x)})
	cColuna := aOpcCol[1]

	// Coluna da data de criação (se a tabela não tiver, o filtro de data é ignorado)
	nColDt := aScan(aCabec, {|x| AllTrim(Upper(x)) == COL_DATA})

	// TWBrowse não aceita array vazio: põe uma linha em branco
	LinhaVazia(aDados, Len(aStru))

	// Janela do tamanho da tela inteira
	DEFINE MSDIALOG oDlg TITLE cTitulo FROM aTamTela[1], aTamTela[2] TO aTamTela[3], aTamTela[4] PIXEL

	// Painel embaixo só para o botão Fechar
	oPnlBot := TPanel():New(0, 0, "", oDlg, , , , , , 0, 20)
	oPnlBot:Align := CONTROL_ALIGN_BOTTOM

	DEFINE SBUTTON FROM 004, 005 TYPE 2 ACTION oDlg:End() ENABLE OF oPnlBot

	// Painel em cima com a pesquisa
	oPnlTop := TPanel():New(0, 0, "", oDlg, , , , , , 0, 36)
	oPnlTop:Align := CONTROL_ALIGN_TOP

	@ 006, 005 SAY "Pesquisar:" SIZE 035, 010 OF oPnlTop PIXEL
	@ 004, 040 MSGET oGetBus VAR cBusca SIZE 200, 010 OF oPnlTop PIXEL
	@ 006, 248 SAY "em:" SIZE 015, 010 OF oPnlTop PIXEL
	@ 004, 265 COMBOBOX oCboCol VAR cColuna ITEMS aOpcCol SIZE 110, 012 OF oPnlTop PIXEL
	@ 004, 380 BUTTON "Filtrar" SIZE 040, 012 OF oPnlTop PIXEL ;
		ACTION FiltraGrade(oBrw, aTodos, aDados, cBusca, aScan(aOpcCol, cColuna) - 1, Len(aStru), oSayQtd, nColDt, dDe, dAte)
	@ 004, 425 BUTTON "Limpar"  SIZE 040, 012 OF oPnlTop PIXEL ;
		ACTION (cBusca := Space(100), cColuna := aOpcCol[1], dDe := CtoD(""), dAte := CtoD(""), ;
		        oGetBus:Refresh(), oCboCol:Refresh(), oGetDe:Refresh(), oGetAte:Refresh(), ;
		        FiltraGrade(oBrw, aTodos, aDados, "", 0, Len(aStru), oSayQtd, nColDt, dDe, dAte))

	// Segunda linha: período da data de criação (ERDAT)
	@ 021, 005 SAY "Criado de:" SIZE 035, 010 OF oPnlTop PIXEL
	@ 019, 040 MSGET oGetDe  VAR dDe  SIZE 055, 010 OF oPnlTop PIXEL
	@ 021, 100 SAY "até:" SIZE 015, 010 OF oPnlTop PIXEL
	@ 019, 117 MSGET oGetAte VAR dAte SIZE 055, 010 OF oPnlTop PIXEL
	oSayQtd := TSay():New(006, 475, {|| ""}, oPnlTop, , , , , , .T., , , 150, 010)
	oSayQtd:SetText(cValToChar(Len(aTodos)) + " registro(s)")

	// Grade ocupa todo o resto da janela
	oBrw := TWBrowse():New(0, 0, 0, 0, , aCabec, aTamanhos, oDlg, , , , , , , , , , , , .F., , .T., , .F., , .T., .T.)
	oBrw:Align := CONTROL_ALIGN_ALLCLIENT
	oBrw:SetArray(aDados)
	oBrw:bLine := {|| aDados[oBrw:nAt]}

	ACTIVATE MSDIALOG oDlg CENTERED

Return

/*=================================================================
Autor: Nicolas B Fernandes
Data: 10/12/2026
Info: Filtra a grade pelo texto digitado (sem diferença de
      maiúscula/minúscula). nCol = 0 procura em todas as colunas;
      maior que 0, só na coluna escolhida.
      Monta o aDados de novo a partir do aTodos (mesmo array que a
      grade usa, por isso esvazia com aSize em vez de criar outro).
*==================================================================*/
Static Function FiltraGrade(oBrw, aTodos, aDados, cBusca, nCol, nQtdCol, oSayQtd, nColDt, dDe, dAte)

	Local cTexto := Upper(AllTrim(cBusca))
	Local nI     := 0
	Local nJ     := 0
	Local lAchou := .F.
	Local cDtLin := ""

	aSize(aDados, 0)

	For nI := 1 To Len(aTodos)

		If Empty(cTexto)
			lAchou := .T.
		ElseIf nCol > 0
			lAchou := cTexto $ Upper(aTodos[nI][nCol])
		Else
			lAchou := .F.
			For nJ := 1 To Len(aTodos[nI])
				If cTexto $ Upper(aTodos[nI][nJ])
					lAchou := .T.
					Exit
				EndIf
			Next nJ
		EndIf

		// Período da data de criação (só se a tabela tiver a coluna)
		If lAchou .And. nColDt > 0 .And. (!Empty(dDe) .Or. !Empty(dAte))
			cDtLin := DtNorm(aTodos[nI][nColDt])
			If Empty(cDtLin)
				lAchou := .F.
			ElseIf !Empty(dDe) .And. cDtLin < DtoS(dDe)
				lAchou := .F.
			ElseIf !Empty(dAte) .And. cDtLin > DtoS(dAte)
				lAchou := .F.
			EndIf
		EndIf

		If lAchou
			aAdd(aDados, aTodos[nI])
		EndIf

	Next nI

	oSayQtd:SetText(cValToChar(Len(aDados)) + " de " + cValToChar(Len(aTodos)) + " registro(s)")

	// TWBrowse não aceita array vazio: põe uma linha em branco
	LinhaVazia(aDados, nQtdCol)

	oBrw:SetArray(aDados)
	oBrw:bLine := {|| aDados[oBrw:nAt]}
	oBrw:GoTop()
	oBrw:Refresh()

Return

/*=================================================================
Autor: Nicolas B Fernandes
Data: 10/12/2026
Info: Deixa a data (texto do SAP) no formato AAAAMMDD para comparar.
      Aceita AAAAMMDD, DD.MM.AAAA e AAAA-MM-DD.
      Data vazia ou zerada (00000000) volta vazia.
*==================================================================*/
Static Function DtNorm(cData)

	Local cRet := AllTrim(cData)

	If SubStr(cRet, 3, 1) == "." .And. SubStr(cRet, 6, 1) == "."
		cRet := Right(cRet, 4) + SubStr(cRet, 4, 2) + Left(cRet, 2)
	Else
		cRet := StrTran(cRet, "-", "")
	EndIf

	If Empty(StrTran(cRet, "0", ""))
		cRet := ""
	EndIf

Return Left(cRet, 8)

/*=================================================================
Autor: Nicolas B Fernandes
Data: 10/12/2026
Info: Se o array estiver vazio, põe uma linha em branco
      (o TWBrowse não aceita array vazio)
*==================================================================*/
Static Function LinhaVazia(aDados, nQtdCol)

	Local aLinha := {}
	Local nI     := 0

	If Len(aDados) == 0
		For nI := 1 To nQtdCol
			aAdd(aLinha, "")
		Next nI
		aAdd(aDados, aLinha)
	EndIf

Return

/*=================================================================
Autor: Otávio Barreiro
Data: 08/12/2026
Info: Confere no INFORMATION_SCHEMA do banco se a tabela existe.
      Mostra a mensagem e devolve .F. quando não existe ou dá erro.
*==================================================================*/
Static Function TabExiste(cBanco, cTabela)

	Local lExiste   := .F.
	Local cAliasQry := GetNextAlias()
	Local cQuery    := ""
	Local cErro     := ""
	Local bErroAnt  := Nil

	cQuery := "SELECT COUNT(*) AS QTD "
	cQuery += "  FROM " + cBanco + ".INFORMATION_SCHEMA.TABLES "
	cQuery += " WHERE TABLE_TYPE = 'BASE TABLE' "
	cQuery += "   AND UPPER(TABLE_NAME) = '" + Upper(cTabela) + "' "

	bErroAnt := ErrorBlock({|oErro| cErro := oErro:Description, Break(oErro)})

	Begin Sequence
		DbUseArea(.T., "TOPCONN", TCGenQry(, , cQuery), cAliasQry, .F., .T.)
	End Sequence

	ErrorBlock(bErroAnt)

	If !Empty(cErro) .Or. Select(cAliasQry) == 0
		MsgStop("Não foi possível consultar o banco '" + cBanco + "'." + CRLF + cErro + CRLF + TCSqlError(), ROTINA)
		Return .F.
	EndIf

	lExiste := (cAliasQry)->QTD > 0

	(cAliasQry)->(DbCloseArea())

	If !lExiste
		MsgStop("A tabela '" + cTabela + "' não existe no banco '" + cBanco + "'.", ROTINA)
	EndIf

Return lExiste
