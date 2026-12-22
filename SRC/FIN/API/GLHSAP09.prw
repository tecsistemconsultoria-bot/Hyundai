#Include 'Protheus.ch'
#Include 'Topconn.ch'

/***********************************************************************
Autor: Nicolas B Fernandes
Data: 14/12/2026
Uso: Glovis
Tipo: Job / Atualizações
Rotina: Financeiro
Função: GLHSAP09
Info: Envia para o Fluig, em JSON, os clientes (SA1) e fornecedores
      (SA2) incluídos ou alterados, para aprovação, junto com os
      e-mails dos aprovadores (cadastro GLHSAP11 - ZZK/ZZI).
      Controle pelo campo A1_XFLUIG / A2_XFLUIG:
        P = Pendente (incluído/alterado, aguardando envio)
        E = Enviado ao Fluig, aguardando aprovação
        A = Aprovado      (gravado pela API de retorno - outro fonte)
        R = Reprovado     (gravado pela API de retorno - outro fonte)
        F = Falha no envio (o job tenta de novo na próxima execução)
      Cada cadastro enviado gera um log na ZZL (evento 06 - Cliente
      ou 07 - Fornecedor).
      22/12/2026: novo layout do Fluig (targetState, comment e
      formFields), com um cadastro por chamada e login OAuth 1.0.
************************************************************************/

/*
+-------------------        GLHSAP09      -------------------------+
| Como funciona:                                                     |
|  1) Lê a SA1 e a SA2 com XFLUIG = 'P' (pendente) ou 'F' (falha).   |
|  2) Monta o JSON { targetState, comment, formFields } e faz um     |
|     POST por cadastro (cada POST abre um processo no Fluig).       |
|  3) Fluig abriu o processo (HTTP 2xx + processInstanceId):         |
|     XFLUIG = 'E' e log pendente (3) com o número do processo.      |
|     Fluig não recebeu: XFLUIG = 'F' e log de erro (2).             |
|  4) A aprovação NÃO vem aqui: o Fluig chama a nossa API depois.    |
|                                                                    |
| Parâmetros (SX6) - se não existirem, usa o valor padrão:          |
|  MV_XFLGURL - URL base do Fluig                                    |
|  MV_XFLGPTH - caminho (path) do serviço de clientes                |
|  MV_XFLGPTF - caminho (path) do serviço de fornecedores            |
|  MV_XFLGCKY - OAuth: Consumer Key                                  |
|  MV_XFLGCSC - OAuth: Consumer Secret                               |
|  MV_XFLGTOK - OAuth: Access Token                                  |
|  MV_XFLGTSE - OAuth: Token Secret                                  |
|  MV_XFLGUTC - horas que faltam para o UTC (padrão 3 = Brasília)    |
|  MV_XFLGEML - e-mail de teste, usado no lugar dos aprovadores.     |
|               Vazio = envia para os aprovadores de verdade.        |
|               Se o parâmetro não existir, a rotina NÃO envia.      |
|  MV_XFLGTSC - targetState do processo de clientes (padrão 30)      |
|  MV_XFLGTSF - targetState do processo de fornecedores (padrão 38)  |
+--------------------------------------------------------------------+
*/

#Define EVENTO_CLI "06"        // evento da ZZL (lista em U_GLH07CBX)
#Define EVENTO_FOR "07"
#Define SEM_PARAM  "#SEMPARAM#"   // indica que o MV_XFLGEML não foi criado
#Define ROTINA     "GLHSAP09"

/*
GLHSAP09 - pelo menu ou pelo Schedule (job)
*/
User Function GLHSAP09(aParam)

	Local cEmpresa   := "01"     // Empresa (usado se não vier do Schedule)
	Local cFilialEmp := "01"     // Filial  (usado se não vier do Schedule)
	Local lAbriuAmb  := .F.
	Local lJob       := .F.
	Local cResumo    := ""

	// Quando roda pelo Schedule, empresa e filial chegam no aParam
	If ValType(aParam) == "A" .And. Len(aParam) >= 2
		cEmpresa   := aParam[1]
		cFilialEmp := aParam[2]
	EndIf

	// Verifica se tem tela ANTES de abrir o ambiente: depois do RpcSetEnv
	// a rotina pode ser vista como job e não mostrar nenhuma mensagem
	lJob := IsBlind()

	// Só abre o ambiente se ainda não estiver aberto
	If Select("SX2") == 0
		RpcSetType(3)
		RpcSetEnv(cEmpresa, cFilialEmp)
		lAbriuAmb := .T.
	EndIf

	// Impede que duas execuções rodem ao mesmo tempo
	If !LockByName(ROTINA, .F., .F.)
		ConOut("[GLHSAP09] Já existe uma execução em andamento. Saindo.")
		If !lJob
			MsgStop("A rotina já está sendo executada. Tente novamente em instantes.", ROTINA)
		EndIf
	Else
		If lJob .Or. lAbriuAmb
			cResumo := Processa09()
		Else
			FWMsgRun(, {|| cResumo := Processa09()}, ROTINA, "Enviando clientes e fornecedores para o Fluig...")
		EndIf
		If !lJob
			MsgInfo(cResumo, ROTINA)
		EndIf
		UnLockByName(ROTINA, .F., .F.)
	EndIf

	If lAbriuAmb
		RpcClearEnv()
	EndIf

Return

/*
Processa09 - envia os clientes e depois os fornecedores
Retorno: texto com o resumo
*/
Static Function Processa09()

	Local cResumo := ""

	ConOut("[GLHSAP09] Início: " + DtoC(Date()) + " " + Time())

	cResumo := "Empresa/filial: " + cEmpAnt + "/" + cFilAnt + CRLF + CRLF
	cResumo += SegAlias("SA1") + CRLF + CRLF + SegAlias("SA2")

	ConOut("[GLHSAP09] Fim: " + StrTran(cResumo, CRLF, " | "))

Return cResumo

/*
SegAlias - chama a ProcAlias protegida: se der erro na leitura da
tabela, devolve o texto do erro em vez de derrubar a rotina
*/
Static Function SegAlias(cAlias)

	Local cRet     := ""
	Local cErro    := ""
	Local bErroAnt := ErrorBlock({|oErr| cErro := oErr:Description + " | " + oErr:ErrorStack, Break(oErr)})

	Begin Sequence
		cRet := ProcAlias(cAlias)
	End Sequence

	ErrorBlock(bErroAnt)

	If !Empty(cErro)
		ConOut("[GLHSAP09] ERRO em " + cAlias + ": " + cErro)
		cRet := "ERRO ao processar " + cAlias + ": " + Left(cErro, 800)
		U_GLH07LOG(IIf(cAlias == "SA1", EVENTO_CLI, EVENTO_FOR), "2", cErro, cAlias, "", "", 0, "", cErro, ROTINA, .T.)
	EndIf

Return cRet

/*
EnvSeguro - chama a EnviaCad protegida: o erro de um cadastro vai para
o log (ZZL) e não impede o envio dos outros
cMsg: volta com o resultado do envio (passar com @)
*/
Static Function EnvSeguro(cAlias, nRecno, cMsg)

	Local lRet     := .F.
	Local cErro    := ""
	Local cPref    := IIf(cAlias == "SA1", "A1_", "A2_")
	Local bErroAnt := ErrorBlock({|oErr| cErro := oErr:Description + " | " + oErr:ErrorStack, Break(oErr)})

	Begin Sequence
		lRet := EnviaCad(cAlias, nRecno, @cMsg)
	End Sequence

	ErrorBlock(bErroAnt)

	If !Empty(cErro)
		lRet := .F.
		cMsg := "ERRO: " + cErro
		ConOut("[GLHSAP09] " + cAlias + " RECNO " + cValToChar(nRecno) + " - " + cMsg)
		(cAlias)->(MsUnlock())
		(cAlias)->(DbGoTo(nRecno))
		U_GLH07LOG(IIf(cAlias == "SA1", EVENTO_CLI, EVENTO_FOR), "2", cMsg, cAlias, CpoCad(cAlias, cPref + "FILIAL"), ;
		           CpoCad(cAlias, cPref + "COD") + CpoCad(cAlias, cPref + "LOJA"), nRecno, "", cErro, ROTINA, .T.)
	EndIf

Return lRet

/*
ProcAlias - lê os cadastros pendentes de uma tabela e envia um a um
cAlias: SA1 (clientes) ou SA2 (fornecedores)
Retorno: texto com o resumo da tabela
*/
Static Function ProcAlias(cAlias)

	Local cPref    := IIf(cAlias == "SA1", "A1_", "A2_")
	Local cNome    := IIf(cAlias == "SA1", "Clientes", "Fornecedores")
	Local cTmp     := GetNextAlias()
	Local cQry     := ""
	Local nOk      := 0
	Local nErro    := 0
	Local cMsg     := ""
	Local cFalha   := ""    // mensagem da primeira falha, para o resumo

	cQry := "SELECT R_E_C_N_O_ RECCAD " + CRLF
	cQry += "  FROM " + RetSqlName(cAlias) + " " + cAlias + " " + CRLF
	cQry += " WHERE " + cAlias + "." + cPref + "FILIAL = '" + xFilial(cAlias) + "' " + CRLF
	cQry += "   AND " + cAlias + "." + cPref + "XFLUIG IN ('P', 'F') " + CRLF
	cQry += "   AND " + cAlias + ".D_E_L_E_T_ = ' ' " + CRLF
	cQry += " ORDER BY " + cAlias + "." + cPref + "COD, " + cAlias + "." + cPref + "LOJA "

	DbUseArea(.T., "TOPCONN", TcGenQry(,, cQry), cTmp, .F., .T.)

	DbSelectArea(cAlias)

	While !(cTmp)->(Eof())

		(cAlias)->(DbGoTo((cTmp)->RECCAD))

		cMsg := ""

		If EnvSeguro(cAlias, (cTmp)->RECCAD, @cMsg)
			nOk++
		Else
			nErro++
			If Empty(cFalha)
				cFalha := cMsg
			EndIf
		EndIf

		(cTmp)->(DbSkip())

	EndDo

	(cTmp)->(DbCloseArea())

Return cNome + " enviados ao Fluig: " + cValToChar(nOk) + CRLF + ;
       cNome + " com falha no envio: " + cValToChar(nErro) + ;
       IIf(Empty(cFalha), "", CRLF + "Primeira falha: " + Left(cFalha, 800))

/*
MontaFluig - monta o JSON que abre o processo no Fluig, com o
cliente/fornecedor posicionado
cAlias: SA1 ou SA2
Vários campos mudam só o final do nome: codigoCliente / codigoFornecedor
*/
Static Function MontaFluig(cAlias)

	Local lCli    := (cAlias == "SA1")
	Local cPref   := IIf(lCli, "A1_", "A2_")
	Local cSuf    := IIf(lCli, "Cliente", "Fornecedor")
	Local oBody   := JsonObject():New()
	Local oForm   := JsonObject():New()
	Local xEstado := IIf(lCli, SuperGetMV("MV_XFLGTSC", .F., 30), SuperGetMV("MV_XFLGTSF", .F., 38))
	Local cCep    := SoDigitos(CpoCad(cAlias, cPref + "CEP"))
	Local dCad    := CpoCad(cAlias, cPref + "DTCAD")
	Local cData   := ""
	Local cTeste  := AllTrim(SuperGetMV("MV_XFLGEML", .F., SEM_PARAM))
	Local aAprov  := {}
	Local nI      := 0

	// O parâmetro pode ter sido criado como texto no SX6
	If ValType(xEstado) == "C"
		xEstado := Val(xEstado)
	EndIf

	// Nos exemplos do Fluig, o CEP do cliente vai com traço e o do fornecedor sem
	If lCli .And. Len(cCep) == 8
		cCep := Left(cCep, 5) + "-" + Right(cCep, 3)
	EndIf

	// Data no formato DD/MM/AAAA
	If ValType(dCad) == "D" .And. !Empty(dCad)
		cData := StrZero(Day(dCad), 2) + "/" + StrZero(Month(dCad), 2) + "/" + StrZero(Year(dCad), 4)
	EndIf

	oForm["codigo" + cSuf]     := AllTrim(CpoCad(cAlias, cPref + "COD"))
	oForm["loja" + cSuf]       := AllTrim(CpoCad(cAlias, cPref + "LOJA"))
	oForm["nome" + cSuf]       := AllTrim(CpoCad(cAlias, cPref + "NOME"))
	oForm["nomeFantasia"]      := AllTrim(CpoCad(cAlias, cPref + "NREDUZ"))
	// Cliente: A1_TIPO (F = consumidor final...) / Fornecedor: A2_TIPO (F, J ou X)
	oForm["tipo" + cSuf]       := AllTrim(CpoCad(cAlias, cPref + "TIPO"))
	oForm["cpfCnpj"]           := AllTrim(CpoCad(cAlias, cPref + "CGC"))
	oForm["inscricaoEstadual"] := AllTrim(CpoCad(cAlias, cPref + "INSCR"))
	oForm["endereco" + cSuf]   := AllTrim(CpoCad(cAlias, cPref + "END"))
	oForm["bairro" + cSuf]     := AllTrim(CpoCad(cAlias, cPref + "BAIRRO"))
	oForm["municipio" + cSuf]  := AllTrim(CpoCad(cAlias, cPref + "MUN"))
	oForm["codigoMunicipio"]   := AllTrim(CpoCad(cAlias, cPref + "COD_MUN"))
	oForm["uf" + cSuf]         := AllTrim(CpoCad(cAlias, cPref + "EST"))
	oForm["cep" + cSuf]        := cCep
	oForm["codigoPaisProtheus"] := AllTrim(CpoCad(cAlias, cPref + "PAIS"))
	oForm["codigoPaisBacen"]   := AllTrim(CpoCad(cAlias, cPref + "CODPAIS"))
	oForm["telefone"]          := SoDigitos(AllTrim(CpoCad(cAlias, cPref + "DDD")) + AllTrim(CpoCad(cAlias, cPref + "TEL")))
	oForm["email"]             := AllTrim(CpoCad(cAlias, cPref + "EMAIL"))
	oForm["dataCadastro"]      := cData

	// Bairro de entrega só existe no cliente
	If lCli
		oForm["codigoBairroEntrega"] := AllTrim(CpoCad(cAlias, "A1_CBAIRRE"))
	EndIf

	// O Fluig pede a lista de aprovadores como texto
	aAprov := MontaAprov(IIf(lCli, "C", "F"), CpoCad(cAlias, cPref + "COD"), CpoCad(cAlias, cPref + "LOJA"))

	// Modo de teste: troca o e-mail de todos os aprovadores
	If !Empty(cTeste) .And. cTeste <> SEM_PARAM
		For nI := 1 To Len(aAprov)
			aAprov[nI]["email"] := cTeste
		Next nI
	EndIf

	oForm["aprovadores"] := AprovTxt(aAprov)

	oBody["targetState"] := xEstado
	oBody["comment"]     := "Cadastro enviado pelo Protheus"
	oBody["formFields"]  := oForm

Return oBody

/*
AprovTxt - transforma a lista de aprovadores em texto
Exemplo: [{"nivel":1,"email":"a@b.com"},{"nivel":2,"email":"c@d.com"}]
Sem aprovador, devolve []
*/
Static Function AprovTxt(aAprov)

	Local cRet := ""
	Local nI   := 0

	For nI := 1 To Len(aAprov)
		cRet += IIf(nI > 1, ",", "") + aAprov[nI]:ToJson()
	Next nI

Return "[" + cRet + "]"

/*
MontaCad - monta o JSON de consulta do cliente/fornecedor posicionado
(usado só pelos GETs do GLHSAP10; o envio ao Fluig usa a MontaFluig)
cAlias: SA1 ou SA2 (os campos mudam só o prefixo: A1_ ou A2_)
*/
Static Function MontaCad(cAlias)

	Local cPref := IIf(cAlias == "SA1", "A1_", "A2_")
	Local cTipo := IIf(cAlias == "SA1", "C", "F")
	Local oCad  := JsonObject():New()
	Local oEnd  := JsonObject():New()
	Local oCont := JsonObject():New()
	Local dCad  := CtoD("")

	oCad["codigo"]            := AllTrim(CpoCad(cAlias, cPref + "COD"))
	oCad["loja"]              := AllTrim(CpoCad(cAlias, cPref + "LOJA"))
	oCad["razaoSocial"]       := AllTrim(CpoCad(cAlias, cPref + "NOME"))
	oCad["nomeFantasia"]      := AllTrim(CpoCad(cAlias, cPref + "NREDUZ"))
	// Tipo de pessoa (F/J): na SA1 é o A1_PESSOA, na SA2 é o A2_TIPO
	oCad["tipoPessoa"]        := AllTrim(CpoCad(cAlias, IIf(cAlias == "SA1", "A1_PESSOA", "A2_TIPO")))
	oCad["cnpj"]              := AllTrim(CpoCad(cAlias, cPref + "CGC"))
	oCad["inscricaoEstadual"] := AllTrim(CpoCad(cAlias, cPref + "INSCR"))

	oEnd["logradouro"]      := AllTrim(CpoCad(cAlias, cPref + "END"))
	oEnd["bairro"]          := AllTrim(CpoCad(cAlias, cPref + "BAIRRO"))
	oEnd["municipio"]       := AllTrim(CpoCad(cAlias, cPref + "MUN"))
	oEnd["codigoMunicipio"] := AllTrim(CpoCad(cAlias, cPref + "COD_MUN"))
	oEnd["uf"]              := AllTrim(CpoCad(cAlias, cPref + "EST"))
	oEnd["cep"]             := AllTrim(CpoCad(cAlias, cPref + "CEP"))
	oCad["endereco"]        := oEnd

	oCont["telefone"] := SoDigitos(AllTrim(CpoCad(cAlias, cPref + "DDD")) + AllTrim(CpoCad(cAlias, cPref + "TEL")))
	oCont["email"]    := AllTrim(CpoCad(cAlias, cPref + "EMAIL"))
	oCad["contato"]   := oCont

	If (cAlias)->(FieldPos(cPref + "DTCAD")) > 0
		dCad := CpoCad(cAlias, cPref + "DTCAD")
	EndIf
	oCad["dataCadastro"] := IIf(Empty(dCad), "", Transform(DtoS(dCad), "@R 9999-99-99"))

	// E-mails dos aprovadores (cadastro GLHSAP11 - tabelas ZZK/ZZI)
	oCad["aprovadores"] := MontaAprov(cTipo, CpoCad(cAlias, cPref + "COD"), CpoCad(cAlias, cPref + "LOJA"))

Return oCad

/*
GLH09CAD - monta o JSON do cliente/fornecedor posicionado para os
GETs do GLHSAP10 (formato de consulta, diferente do envio ao Fluig)
cAlias: SA1 ou SA2 (o registro já precisa estar posicionado)
*/
User Function GLH09CAD(cAlias)
Return MontaCad(cAlias)

/*
CpoCad - lê um campo do registro posicionado. Se o campo não existir
na tabela, devolve vazio (em vez de dar erro)
*/
Static Function CpoCad(cAlias, cCampo)

	Local nPos := (cAlias)->(FieldPos(cCampo))

	If nPos == 0
		Return ""
	EndIf

Return (cAlias)->(FieldGet(nPos))

/*
MontaAprov - monta a lista de aprovadores do cliente/fornecedor
Parâmetros: cTipo   - "C" = Cliente / "F" = Fornecedor
            cCodigo - código (A1_COD / A2_COD)
            cLoja   - loja   (A1_LOJA / A2_LOJA)
Retorno: array de objetos JSON { "nivel": 1, "email": "..." }
         (array vazio se não tiver aprovador cadastrado)
Regra da alçada: se o cliente/fornecedor tem cadastro próprio na ZZK,
usa só ele. Se não tem, usa a alçada geral do tipo (ZZK sem código/loja).
*/
Static Function MontaAprov(cTipo, cCodigo, cLoja)

	Local aAprov := {}
	Local oAprov := Nil
	Local cAlias := GetNextAlias()
	Local cQry   := ""
	Local cEmail := ""
	Local cId    := BuscaAlc(cTipo, cCodigo, cLoja)

	// Sem alçada própria nem geral
	If Empty(cId)
		Return aAprov
	EndIf

	cQry := "SELECT ZZI.ZZI_NIVEL, ZZI.ZZI_APROV " + CRLF
	cQry += "  FROM " + RetSqlName("ZZI") + " ZZI " + CRLF
	cQry += " WHERE ZZI.ZZI_FILIAL = '" + xFilial("ZZI") + "' " + CRLF
	cQry += "   AND ZZI.ZZI_ID     = '" + cId + "' " + CRLF
	cQry += "   AND ZZI.D_E_L_E_T_ = ' ' " + CRLF
	cQry += " ORDER BY ZZI.ZZI_NIVEL, ZZI.ZZI_ITEM "

	DbUseArea(.T., "TOPCONN", TcGenQry(,, cQry), cAlias, .F., .T.)

	While !(cAlias)->(Eof())

		// O e-mail vem do cadastro de usuários do Protheus
		cEmail := AllTrim(UsrRetMail((cAlias)->ZZI_APROV))

		// Aprovador sem e-mail cadastrado não vai para o Fluig
		If !Empty(cEmail)
			oAprov := JsonObject():New()
			oAprov["nivel"] := Val((cAlias)->ZZI_NIVEL)
			oAprov["email"] := cEmail
			aAdd(aAprov, oAprov)
		Else
			ConOut("[GLHSAP09] Aprovador " + (cAlias)->ZZI_APROV + " sem e-mail cadastrado (" + ;
			       cTipo + " " + AllTrim(cCodigo) + "/" + AllTrim(cLoja) + ")")
		EndIf

		(cAlias)->(DbSkip())

	EndDo

	(cAlias)->(DbCloseArea())

Return aAprov

/*
BuscaAlc - acha qual alçada (ZZK) vale para o cliente/fornecedor
1) a própria (mesmo tipo, código e loja)
2) se não tiver, a geral do tipo (código e loja em branco)
Retorno: o ZZK_ID da alçada, ou vazio se não tiver nenhuma
*/
Static Function BuscaAlc(cTipo, cCodigo, cLoja)

	Local cAlias := GetNextAlias()
	Local cQry   := ""
	Local cId    := ""

	cQry := "SELECT TOP 1 ZZK.ZZK_ID " + CRLF
	cQry += "  FROM " + RetSqlName("ZZK") + " ZZK " + CRLF
	cQry += " WHERE ZZK.ZZK_FILIAL = '" + xFilial("ZZK") + "' " + CRLF
	cQry += "   AND ZZK.ZZK_TIPO   = '" + cTipo + "' " + CRLF
	cQry += "   AND ( (ZZK.ZZK_CODIGO = '" + cCodigo + "' AND ZZK.ZZK_LOJA = '" + cLoja + "') " + CRLF
	cQry += "      OR (ZZK.ZZK_CODIGO = ' ' AND ZZK.ZZK_LOJA = ' ') ) " + CRLF
	cQry += "   AND ZZK.D_E_L_E_T_ = ' ' " + CRLF
	// A alçada própria vem na frente da geral
	cQry += " ORDER BY CASE WHEN ZZK.ZZK_CODIGO = ' ' THEN 1 ELSE 0 END "

	DbUseArea(.T., "TOPCONN", TcGenQry(,, cQry), cAlias, .F., .T.)
	If !(cAlias)->(Eof())
		cId := (cAlias)->ZZK_ID
	EndIf
	(cAlias)->(DbCloseArea())

Return cId

/*
EnviaCad - faz o POST do cadastro posicionado no Fluig e atualiza ele
cAlias: SA1 (clientes) ou SA2 (fornecedores)
nRecno: RECNO do cadastro
cMsg: volta com o resultado do envio (passar com @)
Retorno: .T. o Fluig recebeu / .F. falhou
*/
Static Function EnviaCad(cAlias, nRecno, cMsg)

	Local cUrl      := AllTrim(SuperGetMV("MV_XFLGURL", .F., ""))
	Local cPath     := AllTrim(SuperGetMV(IIf(cAlias == "SA1", "MV_XFLGPTH", "MV_XFLGPTF"), .F., ""))
	Local cAuth     := ""
	Local cProcesso := ""
	Local oBody     := MontaFluig(cAlias)
	Local oRest     := Nil
	Local aHeader   := {}
	Local cBody     := ""
	Local cResp     := ""
	Local cErroPost := ""
	Local cHttp     := ""
	Local lPost     := .F.
	Local lRet      := .F.

	cBody := EncodeUTF8(oBody:ToJson())

	// >>> BREAKPOINT: confira o cBody (JSON que vai para o Fluig)
	ConOut("[GLHSAP09] " + cAlias + " - RECNO " + cValToChar(nRecno) + " - JSON: " + Left(cBody, 2000))

	// Acerta as barras: a URL assinada precisa ser igual à URL chamada
	If Right(cUrl, 1) == "/"
		cUrl := Left(cUrl, Len(cUrl) - 1)
	EndIf
	If !Empty(cPath) .And. Left(cPath, 1) <> "/"
		cPath := "/" + cPath
	EndIf

	If Empty(cUrl) .Or. Empty(cPath)
		cMsg := "Parametros MV_XFLGURL / " + IIf(cAlias == "SA1", "MV_XFLGPTH", "MV_XFLGPTF") + " (endereco do Fluig) nao configurados."
	ElseIf AllTrim(SuperGetMV("MV_XFLGEML", .F., SEM_PARAM)) == SEM_PARAM
		cMsg := "Crie o parametro MV_XFLGEML: com um e-mail de teste, ou vazio para enviar aos aprovadores de verdade."
	ElseIf !AssinaOAu("POST", cUrl + cPath, @cAuth, @cMsg)
		ConOut("[GLHSAP09] " + cMsg)
	Else
		// ---------- POST no Fluig ----------
		aAdd(aHeader, "Content-Type: application/json; charset=utf-8")
		aAdd(aHeader, "Accept: application/json")
		aAdd(aHeader, "Authorization: " + cAuth)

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
		ConOut("[GLHSAP09] POST: " + IIf(lPost, "OK", "FALHOU") + " - HTTP: " + cHttp + ;
		       " - resposta: " + IIf(Empty(cResp), "(vazia)", Left(cResp, 500)))

		// ---------- Decide se o Fluig recebeu ----------
		// Precisa do HTTP 2xx e do número do processo aberto
		If lPost .And. Left(cHttp, 1) == "2"
			cProcesso := NumProc(cResp)
			lRet      := !Empty(cProcesso)
		EndIf

		If lRet
			cMsg := "Processo Fluig " + cProcesso + " aberto, aguardando aprovacao"
		ElseIf lPost .And. Left(cHttp, 1) == "2"
			cMsg := "Fluig respondeu HTTP " + cHttp + ", mas sem o numero do processo (processInstanceId)."
		Else
			cMsg := "Fluig nao recebeu (HTTP " + cHttp + "): " + ;
			        IIf(Empty(cErroPost), DecodeUTF8Safe(cResp), cErroPost)
		EndIf
	EndIf

	ConOut("[GLHSAP09] Resultado do envio: " + IIf(lRet, "RECEBIDO", "FALHA") + " - " + cMsg)

	// ---------- Atualiza o cadastro ----------
	AtuCad(cAlias, nRecno, oBody:ToJson(), lRet, cMsg, IIf(Empty(cResp), cErroPost, DecodeUTF8Safe(cResp)))

Return lRet

/*
NumProc - lê o número do processo (processInstanceId) da resposta
Retorno: o número em texto, ou vazio se não vier
*/
Static Function NumProc(cResp)

	Local oResp := JsonObject():New()
	Local xNum  := Nil
	Local cRet  := ""

	// O FromJson devolve texto quando o JSON é inválido
	If !Empty(cResp) .And. ValType(oResp:FromJson(cResp)) <> "C"
		xNum := oResp["processInstanceId"]
		If ValType(xNum) == "N" .And. xNum > 0
			cRet := cValToChar(xNum)
		ElseIf ValType(xNum) == "C"
			cRet := AllTrim(xNum)
		EndIf
	EndIf

Return cRet

/*
AssinaOAu - monta o cabeçalho Authorization do OAuth 1.0 (HMAC-SHA1)
Como funciona: junta método + URL + dados do login num texto, e assina
esse texto com as duas chaves secretas. O Fluig refaz a mesma conta: se
o resultado for igual, ele aceita. As chaves secretas nunca são enviadas.
Parâmetros: cMetodo - POST, GET...
            cUrl    - URL completa, sem parâmetros (?a=b)
            cAuth   - volta com o cabeçalho pronto (passar com @)
            cMsg    - volta com o erro, se der (passar com @)
Retorno: .T. montou / .F. não montou
*/
Static Function AssinaOAu(cMetodo, cUrl, cAuth, cMsg)

	Local cConsKey := AllTrim(SuperGetMV("MV_XFLGCKY", .F., ""))
	Local cConsSec := AllTrim(SuperGetMV("MV_XFLGCSC", .F., ""))
	Local cToken   := AllTrim(SuperGetMV("MV_XFLGTOK", .F., ""))
	Local cTokSec  := AllTrim(SuperGetMV("MV_XFLGTSE", .F., ""))
	Local cHora    := HoraUnix()
	Local cNonce   := ""
	Local cParams  := ""
	Local cBase    := ""
	Local cAssina  := ""

	If Empty(cConsKey) .Or. Empty(cConsSec) .Or. Empty(cToken) .Or. Empty(cTokSec)
		cMsg := "Parametros do login OAuth nao configurados (MV_XFLGCKY, MV_XFLGCSC, MV_XFLGTOK, MV_XFLGTSE)."
		Return .F.
	EndIf

	// Teste com um valor de resultado conhecido (RFC 2202): garante que a
	// função HMAC deste servidor calcula do jeito esperado
	If HmacSha1("what do ya want for nothing?", "Jefe") <> "7/zfauXrL6LSdBbV8YTfnCWafHk="
		cMsg := "A funcao HMAC deste servidor nao gerou o HMAC-SHA1 esperado. Login OAuth nao montado."
		Return .F.
	EndIf

	// Código único por chamada
	cNonce := MD5(cHora + cValToChar(Seconds()) + cValToChar(Randomize(1, 999999)) + cValToChar(ThreadId()), 2)

	// A ordem alfabética dos parâmetros é obrigatória na assinatura
	cParams := "oauth_consumer_key="      + EncOAuth(cConsKey)
	cParams += "&oauth_nonce="            + EncOAuth(cNonce)
	cParams += "&oauth_signature_method=" + "HMAC-SHA1"
	cParams += "&oauth_timestamp="        + cHora
	cParams += "&oauth_token="            + EncOAuth(cToken)
	cParams += "&oauth_version="          + "1.0"

	cBase   := cMetodo + "&" + EncOAuth(cUrl) + "&" + EncOAuth(cParams)
	cAssina := HmacSha1(cBase, EncOAuth(cConsSec) + "&" + EncOAuth(cTokSec))

	cAuth := 'OAuth oauth_consumer_key="'     + EncOAuth(cConsKey) + '"'
	cAuth += ', oauth_token="'                + EncOAuth(cToken)   + '"'
	cAuth += ', oauth_signature_method="HMAC-SHA1"'
	cAuth += ', oauth_timestamp="'            + cHora              + '"'
	cAuth += ', oauth_nonce="'                + EncOAuth(cNonce)   + '"'
	cAuth += ', oauth_version="1.0"'
	cAuth += ', oauth_signature="'            + EncOAuth(cAssina)  + '"'

Return .T.

/*
HmacSha1 - assinatura HMAC-SHA1 em Base64
(3 = SHA1 / 1 = devolve em binário)
*/
Static Function HmacSha1(cTexto, cChave)
Return Encode64(HMAC(cTexto, cChave, 3, 1))

/*
HoraUnix - segundos desde 01/01/1970 em UTC (em texto)
O MV_XFLGUTC diz quantas horas somar na hora do servidor (Brasília = 3)
*/
Static Function HoraUnix()

	Local xHoras := SuperGetMV("MV_XFLGUTC", .F., 3)

	If ValType(xHoras) == "C"
		xHoras := Val(xHoras)
	EndIf

Return AllTrim(Str((Date() - StoD("19700101")) * 86400 + Int(Seconds()) + xHoras * 3600, 15, 0))

/*
EncOAuth - codifica o texto no padrão do OAuth: letras, números e
- . _ ~ ficam iguais; o resto vira %XX (ex.: "/" vira "%2F")
*/
Static Function EncOAuth(cTexto)

	Local cLivres := "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
	Local cHexa   := "0123456789ABCDEF"
	Local cRet    := ""
	Local cLetra  := ""
	Local nI      := 0

	For nI := 1 To Len(cTexto)
		cLetra := SubStr(cTexto, nI, 1)
		If At(cLetra, cLivres) > 0
			cRet += cLetra
		Else
			cRet += "%" + SubStr(cHexa, Int(Asc(cLetra) / 16) + 1, 1) + SubStr(cHexa, Mod(Asc(cLetra), 16) + 1, 1)
		EndIf
	Next nI

Return cRet

/*
AtuCad - grava o XFLUIG e o log (ZZL) do cadastro enviado
*/
Static Function AtuCad(cAlias, nRecno, cJson, lOk, cMsg, cResposta)

	Local aArea   := GetArea()
	Local cPref   := IIf(cAlias == "SA1", "A1_", "A2_")
	Local cEvento := IIf(cAlias == "SA1", EVENTO_CLI, EVENTO_FOR)
	Local cChave  := ""

	DbSelectArea(cAlias)
	(cAlias)->(DbGoTo(nRecno))

	RecLock(cAlias, .F.)
		(cAlias)->(FieldPut(FieldPos(cPref + "XFLUIG"), IIf(lOk, "E", "F")))
	(cAlias)->(MsUnlock())

	// Chave do log: código + loja
	cChave := CpoCad(cAlias, cPref + "COD") + CpoCad(cAlias, cPref + "LOJA")

	// Recebido = pendente (3), aguardando a aprovação; falha = erro (2)
	// O .T. no final grava por cima do log anterior, mesmo se ele for de
	// sucesso (ex.: cliente aprovado que foi alterado e falhou no reenvio)
	U_GLH07LOG(cEvento, IIf(lOk, "3", "2"), cMsg, cAlias, CpoCad(cAlias, cPref + "FILIAL"), cChave, nRecno, ;
	           cJson, cResposta, ROTINA, .T.)

	RestArea(aArea)

Return

/*
SoDigitos - devolve só os números do texto
*/
Static Function SoDigitos(cTexto)

	Local cRet := ""
	Local nI   := 0

	For nI := 1 To Len(cTexto)
		If IsDigit(SubStr(cTexto, nI, 1))
			cRet += SubStr(cTexto, nI, 1)
		EndIf
	Next nI

Return cRet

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
