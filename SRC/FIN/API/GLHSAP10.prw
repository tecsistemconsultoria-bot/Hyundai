#Include 'Protheus.ch'
#Include 'RestFul.ch'

/***********************************************************************
Autor: Nicolas B Fernandes
Data: 14/12/2026
Uso: Glovis
Tipo: API (REST)
Rotina: Financeiro
Função: GLHSAP10
Info: API que o Fluig chama para devolver as aprovações dos clientes
      (SA1) e fornecedores (SA2) enviados pelo GLHSAP09.
        POST /glhsap10/clientes      -> atualiza a SA1
        POST /glhsap10/fornecedores  -> atualiza a SA2
      21/12/2026: consultas
        GET  /glhsap10/clientes      -> consulta a SA1
        GET  /glhsap10/fornecedores  -> consulta a SA2
        Filtro opcional ?cnpj= (só números). Sem cnpj = lista
        paginada (?page=1&pageSize=50, máximo 500 por página).
        Cada cadastro vem no mesmo formato do envio do GLHSAP09
        (U_GLH09CAD), mais o status e o motivo do Fluig.
      Para cada item: aprovado = A, reprovado = R no campo XFLUIG,
      e grava o motivo no campo XMOTFL (limpa quando aprovado).
      22/12/2026: a lista passou a vir como "aprovacoes_cliente" ou
      "aprovacoes_fornecedor" (o nome antigo "aprovacoes" ainda vale).
      Cada item gera um log na ZZL (evento 06 - Cliente ou
      07 - Fornecedor).
************************************************************************/

/*
+-------------------        GLHSAP10      -------------------------+
| Corpo que o Fluig envia:                                           |
|  Clientes: "aprovacoes_cliente" / Fornecedores:                    |
|  "aprovacoes_fornecedor"                                           |
|  { "aprovacoes_cliente": [                                         |
|      { "codigo": "000123", "loja": "01",                           |
|        "razaoSocial": "...", "cnpj": "12345678000195",             |
|        "aprovado": true, "motivo": "" } ] }                        |
|                                                                    |
| Resposta (HTTP 200), um resultado por item:                        |
|  { "resultados": [                                                 |
|      { "codigo": "000123", "loja": "01",                           |
|        "sucesso": true, "mensagem": "Aprovacao gravada" } ] }      |
|                                                                    |
| Regras de cada item:                                               |
|  - Código + loja precisam existir na tabela.                       |
|  - O CNPJ precisa ser o mesmo do cadastro.                         |
|  - O cadastro precisa estar com status E (enviado). Se estiver P,  |
|    foi alterado depois do envio: a aprovação é de dados antigos,   |
|    então é recusada e o GLHSAP09 envia de novo.                    |
+--------------------------------------------------------------------+
*/

#Define ROTINA "GLHSAP10"

WSRESTFUL GLHSAP10 DESCRIPTION "Aprovacoes do Fluig - clientes e fornecedores"

	WSDATA cnpj     AS STRING  OPTIONAL
	WSDATA page     AS INTEGER OPTIONAL
	WSDATA pageSize AS INTEGER OPTIONAL

	WSMETHOD GET CLIENTES      DESCRIPTION "Consulta clientes"     WSSYNTAX "/glhsap10/clientes?cnpj=&page=&pageSize="     PATH "/glhsap10/clientes"
	WSMETHOD GET FORNECEDORES  DESCRIPTION "Consulta fornecedores" WSSYNTAX "/glhsap10/fornecedores?cnpj=&page=&pageSize=" PATH "/glhsap10/fornecedores"

	WSMETHOD POST CLIENTES     DESCRIPTION "Recebe as aprovacoes de clientes"     WSSYNTAX "/glhsap10/clientes"     PATH "/glhsap10/clientes"
	WSMETHOD POST FORNECEDORES DESCRIPTION "Recebe as aprovacoes de fornecedores" WSSYNTAX "/glhsap10/fornecedores" PATH "/glhsap10/fornecedores"

END WSRESTFUL

/*
GET /glhsap10/clientes
*/
WSMETHOD GET CLIENTES WSRECEIVE cnpj, page, pageSize WSSERVICE GLHSAP10
Return Consulta(Self, "SA1")

/*
GET /glhsap10/fornecedores
*/
WSMETHOD GET FORNECEDORES WSRECEIVE cnpj, page, pageSize WSSERVICE GLHSAP10
Return Consulta(Self, "SA2")

/*
POST /glhsap10/clientes
*/
WSMETHOD POST CLIENTES WSSERVICE GLHSAP10
Return Recebe(Self, "SA1")

/*
POST /glhsap10/fornecedores
*/
WSMETHOD POST FORNECEDORES WSSERVICE GLHSAP10
Return Recebe(Self, "SA2")

/*
Recebe - lê o corpo, processa cada aprovação e devolve o resultado
cAlias: SA1 (clientes) ou SA2 (fornecedores)
*/
Static Function Recebe(oWs, cAlias)

	Local cBody     := ""
	Local cErroJson := ""
	Local cLista    := IIf(cAlias == "SA1", "aprovacoes_cliente", "aprovacoes_fornecedor")
	Local oBody     := JsonObject():New()
	Local oResp     := JsonObject():New()
	Local aAprov    := {}
	Local aResult   := {}
	Local nI        := 0

	oWs:SetContentType("application/json")

	cBody := oWs:GetContent()

	// >>> BREAKPOINT: confira o cBody (JSON que o Fluig mandou)
	ConOut("[GLHSAP10] " + cAlias + " - recebido: " + Left(cBody, 1000))

	// Corpo vazio ou JSON inválido: recusa a chamada inteira
	If Empty(cBody)
		SetRestFault(400, EncodeUTF8("Corpo da requisicao vazio."))
		Return .F.
	EndIf

	cErroJson := oBody:FromJson(cBody)

	If ValType(cErroJson) == "C"
		SetRestFault(400, EncodeUTF8("JSON invalido: " + cErroJson))
		Return .F.
	EndIf

	aAprov := oBody[cLista]

	// Nome antigo da lista: continua aceito
	If ValType(aAprov) <> "A"
		aAprov := oBody["aprovacoes"]
	EndIf

	If ValType(aAprov) <> "A" .Or. Len(aAprov) == 0
		SetRestFault(400, EncodeUTF8("O JSON precisa ter a lista '" + cLista + "' com pelo menos um item."))
		Return .F.
	EndIf

	// Processa um item por vez: o erro de um não impede os outros
	For nI := 1 To Len(aAprov)
		aAdd(aResult, GravaAprov(cAlias, aAprov[nI]))
	Next nI

	oResp["resultados"] := aResult

	oWs:SetResponse(EncodeUTF8(oResp:ToJson()))

Return .T.

/*
Consulta - GET de clientes (SA1) ou fornecedores (SA2)
Resposta:
 { "items": [ {cadastro}, ... ], "page": 1, "pageSize": 50,
   "total": 123, "hasNext": true }
*/
Static Function Consulta(oWs, cAlias)

	Local cErro    := ""
	Local lRet     := .F.
	Local bErroAnt := ErrorBlock({|oErr| cErro := oErr:Description + " | " + oErr:ErrorStack, Break(oErr)})

	// Se der erro no meio, devolve o texto do erro na resposta (em vez de um 500 vazio)
	Begin Sequence
		lRet := ConsExec(oWs, cAlias)
	Recover
		lRet := .F.
	End Sequence

	ErrorBlock(bErroAnt)

	If !Empty(cErro)
		ConOut("[GLHSAP10] ERRO no GET " + cAlias + ": " + cErro)
		SetRestFault(500, EncodeUTF8(Left(cErro, 2000)))
		lRet := .F.
	EndIf

Return lRet

/*
ConsExec - executa a consulta (chamada pela Consulta, que trata o erro)
*/
Static Function ConsExec(oWs, cAlias)

	Local aArea     := GetArea()
	Local cPref     := IIf(cAlias == "SA1", "A1_", "A2_")
	Local cCnpj     := ""
	Local nPage     := 1
	Local nPageSize := 50
	Local nTotal    := 0
	Local cWhere    := ""
	Local cQry      := ""
	Local cTmp      := ""
	Local oResp     := JsonObject():New()
	Local oCad      := Nil
	Local aItems    := {}

	oWs:SetContentType("application/json")

	// ---------- Parâmetros da URL ----------
	If ValType(oWs:cnpj) == "C"
		cCnpj := SoNumeros(oWs:cnpj)   // só números (também evita SQL injection)
	EndIf
	If ValType(oWs:page) == "N" .And. oWs:page > 0
		nPage := Int(oWs:page)
	EndIf
	If ValType(oWs:pageSize) == "N" .And. oWs:pageSize > 0
		nPageSize := Min(Int(oWs:pageSize), 500)
	EndIf

	// Com CNPJ: busca só ele (página única)
	If !Empty(cCnpj)
		nPage     := 1
		nPageSize := 500
	EndIf

	// ---------- Filtro ----------
	cWhere := " WHERE " + cPref + "FILIAL = '" + xFilial(cAlias) + "' " + CRLF
	cWhere += "   AND D_E_L_E_T_ = ' ' " + CRLF
	If !Empty(cCnpj)
		cWhere += "   AND " + cPref + "CGC = '" + cCnpj + "' " + CRLF
	EndIf

	// ---------- Total de registros ----------
	cTmp := GetNextAlias()
	cQry := "SELECT COUNT(*) TOTAL FROM " + RetSqlName(cAlias) + CRLF + cWhere
	DbUseArea(.T., "TOPCONN", TcGenQry(,, cQry), cTmp, .F., .T.)
	nTotal := (cTmp)->TOTAL
	(cTmp)->(DbCloseArea())

	// ---------- Página pedida ----------
	cTmp := GetNextAlias()
	cQry := "SELECT R_E_C_N_O_ RECCAD FROM " + RetSqlName(cAlias) + CRLF + cWhere
	cQry += " ORDER BY " + cPref + "COD, " + cPref + "LOJA " + CRLF
	cQry += " OFFSET " + cValToChar((nPage - 1) * nPageSize) + " ROWS " + ;
	        "FETCH NEXT " + cValToChar(nPageSize) + " ROWS ONLY "

	// >>> BREAKPOINT: confira a cQry
	ConOut("[GLHSAP10] GET " + cAlias + " - cnpj: " + IIf(Empty(cCnpj), "(todos)", cCnpj) + ;
	       " - pagina " + cValToChar(nPage) + " de " + cValToChar(nPageSize))

	DbUseArea(.T., "TOPCONN", TcGenQry(,, cQry), cTmp, .F., .T.)

	DbSelectArea(cAlias)

	While !(cTmp)->(Eof())

		(cAlias)->(DbGoTo((cTmp)->RECCAD))

		// Mesmo formato do envio ao Fluig (GLHSAP09)
		oCad := U_GLH09CAD(cAlias)

		// Mais o status e o motivo do Fluig
		oCad["statusFluig"] := AllTrim(LeCampo(cAlias, cPref + "XFLUIG"))
		oCad["motivoFluig"] := AllTrim(LeCampo(cAlias, cPref + "XMOTFL"))

		aAdd(aItems, oCad)

		(cTmp)->(DbSkip())

	EndDo

	(cTmp)->(DbCloseArea())

	oResp["items"]    := aItems
	oResp["page"]     := nPage
	oResp["pageSize"] := nPageSize
	oResp["total"]    := nTotal
	oResp["hasNext"]  := (nPage * nPageSize) < nTotal

	oWs:SetResponse(EncodeUTF8(oResp:ToJson()))

	RestArea(aArea)

Return .T.

/*
SoNumeros - devolve só os números do texto
*/
Static Function SoNumeros(cTexto)

	Local cRet := ""
	Local nI   := 0

	For nI := 1 To Len(cTexto)
		If IsDigit(SubStr(cTexto, nI, 1))
			cRet += SubStr(cTexto, nI, 1)
		EndIf
	Next nI

Return cRet

/*
GravaAprov - grava UMA aprovação no cadastro (SA1 ou SA2)
Retorno: objeto JSON com o resultado do item
*/
Static Function GravaAprov(cAlias, oItem)

	Local aArea    := GetArea()
	Local oRet     := JsonObject():New()
	Local cPref    := IIf(cAlias == "SA1", "A1_", "A2_")
	Local cEvento  := IIf(cAlias == "SA1", "06", "07")
	Local cCodigo  := ""
	Local cLoja    := ""
	Local cCnpj    := ""
	Local cMotivo  := ""
	Local cStatus  := ""
	Local cMsg     := ""
	Local cChave   := ""
	Local lAprov   := .F.
	Local lOk      := .F.
	Local nTamMot  := TamSX3(cPref + "XMOTFL")[1]

	cCodigo := TextoJson(oItem, "codigo")
	cLoja   := TextoJson(oItem, "loja")
	cCnpj   := TextoJson(oItem, "cnpj")
	cMotivo := TextoJson(oItem, "motivo")

	oRet["codigo"] := cCodigo
	oRet["loja"]   := cLoja

	// Ajusta código e loja ao tamanho do campo para o DbSeek
	cCodigo := PadR(cCodigo, TamSX3(cPref + "COD")[1])
	cLoja   := PadR(cLoja  , TamSX3(cPref + "LOJA")[1])
	cChave  := cCodigo + cLoja

	DbSelectArea(cAlias)
	(cAlias)->(DbSetOrder(1))   // FILIAL + COD + LOJA

	Do Case

		Case ValType(oItem["aprovado"]) <> "L"
			cMsg := "Campo 'aprovado' precisa ser true ou false."

		Case Empty(cCodigo) .Or. Empty(cLoja)
			cMsg := "Codigo e loja sao obrigatorios."

		Case !(cAlias)->(DbSeek(xFilial(cAlias) + cChave))
			cMsg := "Codigo + loja nao encontrado no Protheus."

		Case !Empty(cCnpj) .And. AllTrim(LeCampo(cAlias, cPref + "CGC")) <> cCnpj
			cMsg := "CNPJ diferente do cadastro no Protheus."

		Case LeCampo(cAlias, cPref + "XFLUIG") == "P"
			cMsg := "Cadastro alterado depois do envio. Sera enviado de novo para aprovacao."

		Case LeCampo(cAlias, cPref + "XFLUIG") <> "E"
			cMsg := "Cadastro nao esta aguardando aprovacao (status " + LeCampo(cAlias, cPref + "XFLUIG") + ")."

		Otherwise
			lAprov  := oItem["aprovado"]
			cStatus := IIf(lAprov, "A", "R")

			RecLock(cAlias, .F.)
				(cAlias)->(FieldPut(FieldPos(cPref + "XFLUIG"), cStatus))
				// Aprovado limpa o motivo; reprovado grava (cortado no tamanho do campo)
				(cAlias)->(FieldPut(FieldPos(cPref + "XMOTFL"), IIf(lAprov, "", Left(cMotivo, nTamMot))))
			(cAlias)->(MsUnlock())

			lOk  := .T.
			cMsg := IIf(lAprov, "Aprovado no Fluig", "Reprovado no Fluig: " + cMotivo)

	EndCase

	ConOut("[GLHSAP10] " + cAlias + " " + AllTrim(cChave) + " - " + IIf(lOk, "OK", "RECUSADO") + " - " + cMsg)

	// Log na ZZL: o motivo completo fica aqui, mesmo se for maior que o campo
	U_GLH07LOG(cEvento, IIf(lOk, "1", "2"), cMsg, cAlias, xFilial(cAlias), cChave, ;
	           IIf(lOk, (cAlias)->(Recno()), 0), DecodeUTF8Safe(oItem:ToJson()), cMsg, ROTINA)

	oRet["sucesso"]  := lOk
	oRet["mensagem"] := cMsg

	RestArea(aArea)

Return oRet

/*
LeCampo - lê o campo do registro posicionado (o nome muda: A1_ ou A2_)
*/
Static Function LeCampo(cAlias, cCampo)
Return (cAlias)->(FieldGet(FieldPos(cCampo)))

/*
TextoJson - lê uma propriedade do JSON como texto (sem espaços)
Se não existir ou não for texto, devolve vazio
*/
Static Function TextoJson(oItem, cProp)

	Local xValor := oItem[cProp]

	If ValType(xValor) == "C"
		Return AllTrim(DecodeUTF8Safe(xValor))
	ElseIf ValType(xValor) == "N"
		Return AllTrim(cValToChar(xValor))
	EndIf

Return ""

/*
DecodeUTF8Safe - o Fluig manda em UTF-8; se não der para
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
