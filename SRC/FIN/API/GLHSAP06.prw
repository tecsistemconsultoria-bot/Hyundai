#Include 'Protheus.ch'

/***********************************************************************
Autor: Otávio Barreiro
Data: 08/12/2026
Uso: Glovis
Tipo: Atualizações
Rotina: Financeiro
Função: GLHSAP06
Info: Tela Doc Mapping - mostra a tabela TOTVS_IF_RC_DOC_MAPPING
      (banco PROTHEUS_SAP_EAI) em uma grade, só para consulta.
************************************************************************/

// Banco e tabela que a tela mostra
#Define BANCO_EAI  "PROTHEUS_SAP_EAI"
#Define TABELA     "TOTVS_IF_RC_DOC_MAPPING"
#Define TITULO     "Doc Mapping"
#Define ROTINA     "GLHSAP06"

User Function GLHSAP06()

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
	Local aTamTela  := FwGetDialogSize(oMainWnd)   // tamanho da área útil da tela

	// Nome completo (banco.dbo.tabela): não precisa de USE,
	// então a conexão do Protheus continua no banco dele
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

	// TWBrowse não aceita array vazio: põe uma linha em branco
	If Len(aDados) == 0
		aLinha := {}
		For nI := 1 To Len(aStru)
			aAdd(aLinha, "")
		Next nI
		aAdd(aDados, aLinha)
	EndIf

	// Janela do tamanho da tela inteira
	DEFINE MSDIALOG oDlg TITLE cTitulo FROM aTamTela[1], aTamTela[2] TO aTamTela[3], aTamTela[4] PIXEL

	// Painel embaixo só para o botão Fechar
	oPnlBot := TPanel():New(0, 0, "", oDlg, , , , , , 0, 20)
	oPnlBot:Align := CONTROL_ALIGN_BOTTOM

	DEFINE SBUTTON FROM 004, 005 TYPE 2 ACTION oDlg:End() ENABLE OF oPnlBot

	// Grade ocupa todo o resto da janela
	oBrw := TWBrowse():New(0, 0, 0, 0, , aCabec, aTamanhos, oDlg, , , , , , , , , , , , .F., , .T., , .F., , .T., .T.)
	oBrw:Align := CONTROL_ALIGN_ALLCLIENT
	oBrw:SetArray(aDados)
	oBrw:bLine := {|| aDados[oBrw:nAt]}

	ACTIVATE MSDIALOG oDlg CENTERED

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
