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
************************************************************************/

/*
+-------------------        GLHSAP09      -------------------------+
| Como funciona:                                                     |
|  1) Lê a SA1 e a SA2 com XFLUIG = 'P' (pendente) ou 'F' (falha).   |
|  2) Monta o JSON { "clientes": [...] } / { "fornecedores": [...] } |
|     em lotes de MV_XFLGLOT e faz um POST por lote.                 |
|  3) Fluig recebeu (HTTP 2xx): XFLUIG = 'E' e log pendente (3).     |
|     Fluig não recebeu: XFLUIG = 'F' e log de erro (2).             |
|  4) A aprovação NÃO vem aqui: o Fluig chama a nossa API depois.    |
|                                                                    |
| Parâmetros (SX6) - se não existirem, usa o valor padrão:          |
|  MV_XFLGURL - URL base do Fluig                                    |
|  MV_XFLGPTH - caminho (path) do serviço de clientes                |
|  MV_XFLGPTF - caminho (path) do serviço de fornecedores            |
|  MV_XFLGUSR - usuário (Basic Auth). Em branco = sem autenticação  |
|  MV_XFLGPSW - senha (Basic Auth)                                   |
|  MV_XFLGLOT - quantos cadastros por envio (padrão 50)              |
+--------------------------------------------------------------------+
*/

#Define EVENTO_CLI "06"        // evento da ZZL (lista em U_GLH07CBX)
#Define EVENTO_FOR "07"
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

	// Só abre o ambiente se ainda não estiver aberto
	If Select("SX2") == 0
		RpcSetType(3)
		RpcSetEnv(cEmpresa, cFilialEmp)
		lAbriuAmb := .T.
	EndIf

	lJob := IsBlind()

	// Impede que duas execuções rodem ao mesmo tempo
	If !LockByName(ROTINA, .F., .F.)
		ConOut("[GLHSAP09] Já existe uma execução em andamento. Saindo.")
		If !lJob
			MsgStop("A rotina já está sendo executada. Tente novamente em instantes.", ROTINA)
		EndIf
	Else
		If lJob
			cResumo := Processa09()
		Else
			FWMsgRun(, {|| cResumo := Processa09()}, ROTINA, "Enviando clientes e fornecedores para o Fluig...")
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

	cResumo := ProcAlias("SA1") + CRLF + CRLF + ProcAlias("SA2")

	ConOut("[GLHSAP09] Fim: " + StrTran(cResumo, CRLF, " | "))

Return cResumo

/*
ProcAlias - lê os cadastros pendentes de uma tabela e envia em lotes
cAlias: SA1 (clientes) ou SA2 (fornecedores)
Retorno: texto com o resumo da tabela
*/
Static Function ProcAlias(cAlias)

	Local cPref    := IIf(cAlias == "SA1", "A1_", "A2_")
	Local cNome    := IIf(cAlias == "SA1", "Clientes", "Fornecedores")
	Local nLote    := SuperGetMV("MV_XFLGLOT", .F., 50)
	Local cTmp     := GetNextAlias()
	Local cQry     := ""
	Local aLote    := {}    // objetos JSON do lote
	Local aRecnos  := {}    // RECNO de cada cadastro do lote (mesma ordem)
	Local nOk      := 0
	Local nErro    := 0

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

		aAdd(aLote  , MontaCad(cAlias))
		aAdd(aRecnos, (cTmp)->RECCAD)

		(cTmp)->(DbSkip())

		// Lote cheio, ou acabaram os cadastros: envia
		If Len(aLote) >= nLote .Or. (cTmp)->(Eof())
			If EnviaLote(cAlias, aLote, aRecnos)
				nOk += Len(aLote)
			Else
				nErro += Len(aLote)
			EndIf
			aLote   := {}
			aRecnos := {}
		EndIf

	EndDo

	(cTmp)->(DbCloseArea())

Return cNome + " enviados ao Fluig: " + cValToChar(nOk) + CRLF + ;
       cNome + " com falha no envio: " + cValToChar(nErro)

/*
MontaCad - monta o objeto JSON do cliente/fornecedor posicionado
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
GLH09CAD - monta o JSON do cliente/fornecedor posicionado (mesmo
formato do envio ao Fluig). Usado também pelos GETs do GLHSAP10.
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
*/
Static Function MontaAprov(cTipo, cCodigo, cLoja)

	Local aAprov := {}
	Local oAprov := Nil
	Local cAlias := GetNextAlias()
	Local cQry   := ""
	Local cEmail := ""

	cQry := "SELECT ZZI.ZZI_NIVEL, ZZI.ZZI_APROV " + CRLF
	cQry += "  FROM " + RetSqlName("ZZK") + " ZZK " + CRLF
	cQry += " INNER JOIN " + RetSqlName("ZZI") + " ZZI " + CRLF
	cQry += "    ON ZZI.ZZI_FILIAL = '" + xFilial("ZZI") + "' " + CRLF
	cQry += "   AND ZZI.ZZI_ID     = ZZK.ZZK_ID " + CRLF
	cQry += "   AND ZZI.D_E_L_E_T_ = ' ' " + CRLF
	cQry += " WHERE ZZK.ZZK_FILIAL = '" + xFilial("ZZK") + "' " + CRLF
	cQry += "   AND ZZK.ZZK_TIPO   = '" + cTipo + "' " + CRLF
	cQry += "   AND ZZK.ZZK_CODIGO = '" + cCodigo + "' " + CRLF
	cQry += "   AND ZZK.ZZK_LOJA   = '" + cLoja + "' " + CRLF
	cQry += "   AND ZZK.D_E_L_E_T_ = ' ' " + CRLF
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
EnviaLote - faz o POST de um lote no Fluig e atualiza cada cadastro
cAlias: SA1 (clientes) ou SA2 (fornecedores)
Retorno: .T. o Fluig recebeu / .F. falhou
*/
Static Function EnviaLote(cAlias, aLote, aRecnos)

	Local cUrl      := AllTrim(SuperGetMV("MV_XFLGURL", .F., ""))
	Local cPath     := AllTrim(SuperGetMV(IIf(cAlias == "SA1", "MV_XFLGPTH", "MV_XFLGPTF"), .F., ""))
	Local cUsuario  := AllTrim(SuperGetMV("MV_XFLGUSR", .F., ""))
	Local cSenha    := AllTrim(SuperGetMV("MV_XFLGPSW", .F., ""))
	Local cLista    := IIf(cAlias == "SA1", "clientes", "fornecedores")
	Local oBody     := JsonObject():New()
	Local oRest     := Nil
	Local aHeader   := {}
	Local cBody     := ""
	Local cResp     := ""
	Local cErroPost := ""
	Local cHttp     := ""
	Local cMsg      := ""
	Local lPost     := .F.
	Local lRet      := .F.

	oBody[cLista] := aLote
	cBody := EncodeUTF8(oBody:ToJson())

	// >>> BREAKPOINT: confira o cBody (JSON que vai para o Fluig)
	ConOut("[GLHSAP09] " + cAlias + " - lote com " + cValToChar(Len(aLote)) + " cadastro(s) - JSON: " + Left(cBody, 1000))

	If Empty(cUrl) .Or. Empty(cPath)
		cMsg := "Parametros MV_XFLGURL / " + IIf(cAlias == "SA1", "MV_XFLGPTH", "MV_XFLGPTF") + " (endereco do Fluig) nao configurados."
	Else
		// ---------- POST no Fluig ----------
		aAdd(aHeader, "Content-Type: application/json; charset=utf-8")
		aAdd(aHeader, "Accept: application/json")
		If !Empty(cUsuario)
			aAdd(aHeader, "Authorization: Basic " + Encode64(cUsuario + ":" + cSenha))
		EndIf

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
		// Por enquanto: HTTP 2xx = recebeu. Quando o Fluig passar o
		// layout da resposta, ler o campo de "recebido" aqui.
		lRet := lPost .And. Left(cHttp, 1) == "2"

		If lRet
			cMsg := "Enviado ao Fluig, aguardando aprovacao"
		Else
			cMsg := "Fluig nao recebeu (HTTP " + cHttp + "): " + ;
			        IIf(Empty(cErroPost), DecodeUTF8Safe(cResp), cErroPost)
		EndIf
	EndIf

	ConOut("[GLHSAP09] Resultado do lote: " + IIf(lRet, "RECEBIDO", "FALHA") + " - " + cMsg)

	// ---------- Atualiza cada cadastro do lote ----------
	AtuCadastros(cAlias, aRecnos, aLote, lRet, cMsg, IIf(Empty(cResp), cErroPost, DecodeUTF8Safe(cResp)))

Return lRet

/*
AtuCadastros - grava o XFLUIG e o log (ZZL) de cada cadastro do lote
*/
Static Function AtuCadastros(cAlias, aRecnos, aLote, lOk, cMsg, cResposta)

	Local aArea   := GetArea()
	Local cPref   := IIf(cAlias == "SA1", "A1_", "A2_")
	Local cEvento := IIf(cAlias == "SA1", EVENTO_CLI, EVENTO_FOR)
	Local cChave  := ""
	Local nI      := 0

	DbSelectArea(cAlias)

	For nI := 1 To Len(aRecnos)

		(cAlias)->(DbGoTo(aRecnos[nI]))

		RecLock(cAlias, .F.)
			(cAlias)->(FieldPut(FieldPos(cPref + "XFLUIG"), IIf(lOk, "E", "F")))
		(cAlias)->(MsUnlock())

		// Chave do log: código + loja
		cChave := CpoCad(cAlias, cPref + "COD") + CpoCad(cAlias, cPref + "LOJA")

		// Recebido = pendente (3), aguardando a aprovação; falha = erro (2)
		U_GLH07LOG(cEvento, IIf(lOk, "3", "2"), cMsg, cAlias, CpoCad(cAlias, cPref + "FILIAL"), cChave, aRecnos[nI], ;
		           aLote[nI]:ToJson(), cResposta, ROTINA)

	Next nI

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
