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
      Para cada item: aprovado = A, reprovado = R no campo XFLUIG,
      e grava o motivo no campo XMOTFL (limpa quando aprovado).
      Cada item gera um log na ZZL (evento 06 - Cliente ou
      07 - Fornecedor).
************************************************************************/

/*
+-------------------        GLHSAP10      -------------------------+
| Corpo que o Fluig envia:                                           |
|  { "aprovacoes": [                                                 |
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

	WSMETHOD POST CLIENTES     DESCRIPTION "Recebe as aprovacoes de clientes"     WSSYNTAX "/glhsap10/clientes"     PATH "/glhsap10/clientes"
	WSMETHOD POST FORNECEDORES DESCRIPTION "Recebe as aprovacoes de fornecedores" WSSYNTAX "/glhsap10/fornecedores" PATH "/glhsap10/fornecedores"

END WSRESTFUL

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

	aAprov := oBody["aprovacoes"]

	If ValType(aAprov) <> "A" .Or. Len(aAprov) == 0
		SetRestFault(400, EncodeUTF8("O JSON precisa ter a lista 'aprovacoes' com pelo menos um item."))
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
