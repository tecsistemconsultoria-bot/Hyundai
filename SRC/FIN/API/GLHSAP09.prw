#Include 'Protheus.ch'
#Include 'Topconn.ch'

/***********************************************************************
Autor: Nicolas B Fernandes
Data: 14/12/2026
Uso: Glovis
Tipo: Job / Atualizações
Rotina: Financeiro
Função: GLHSAP09
Info: Envia para o Fluig, em JSON, os clientes (SA1) incluídos ou
      alterados, para aprovação.
      Controle pelo campo A1_XFLUIG:
        P = Pendente (incluído/alterado, aguardando envio)
        E = Enviado ao Fluig, aguardando aprovação
        A = Aprovado      (gravado pela API de retorno - outro fonte)
        R = Reprovado     (gravado pela API de retorno - outro fonte)
        F = Falha no envio (o job tenta de novo na próxima execução)
      Cada cliente enviado gera um log na ZZL (evento 06 - Cliente).
************************************************************************/

/*
+-------------------        GLHSAP09      -------------------------+
| Como funciona:                                                     |
|  1) Lê a SA1 com A1_XFLUIG = 'P' (pendente) ou 'F' (falha).        |
|  2) Monta o JSON { "clientes": [ ... ] } em lotes de MV_XFLGLOT    |
|     clientes e faz um POST por lote.                               |
|  3) Fluig recebeu (HTTP 2xx): A1_XFLUIG = 'E' e log pendente (3).  |
|     Fluig não recebeu: A1_XFLUIG = 'F' e log de erro (2).          |
|  4) A aprovação NÃO vem aqui: o Fluig chama a nossa API depois.    |
|                                                                    |
| Parâmetros (SX6) - se não existirem, usa o valor padrão:          |
|  MV_XFLGURL - URL base do Fluig                                    |
|  MV_XFLGPTH - caminho (path) do serviço de clientes                |
|  MV_XFLGUSR - usuário (Basic Auth). Em branco = sem autenticação  |
|  MV_XFLGPSW - senha (Basic Auth)                                   |
|  MV_XFLGLOT - quantos clientes por envio (padrão 50)               |
+--------------------------------------------------------------------+
*/

#Define EVENTO_CLI "06"        // evento da ZZL (lista em U_GLH07CBX)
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
			FWMsgRun(, {|| cResumo := Processa09()}, ROTINA, "Enviando clientes para o Fluig...")
			MsgInfo(cResumo, ROTINA)
		EndIf
		UnLockByName(ROTINA, .F., .F.)
	EndIf

	If lAbriuAmb
		RpcClearEnv()
	EndIf

Return

/*
Processa09 - lê os clientes pendentes e envia em lotes
Retorno: texto com o resumo
*/
Static Function Processa09()

	Local nLote    := SuperGetMV("MV_XFLGLOT", .F., 50)
	Local cAlias   := GetNextAlias()
	Local cQry     := ""
	Local aLote    := {}    // objetos JSON dos clientes do lote
	Local aRecnos  := {}    // RECNO de cada cliente do lote (mesma ordem)
	Local nOk      := 0
	Local nErro    := 0
	Local cResumo  := ""

	ConOut("[GLHSAP09] Início: " + DtoC(Date()) + " " + Time())

	cQry := "SELECT R_E_C_N_O_ RECSA1 " + CRLF
	cQry += "  FROM " + RetSqlName("SA1") + " SA1 " + CRLF
	cQry += " WHERE SA1.A1_FILIAL  = '" + xFilial("SA1") + "' " + CRLF
	cQry += "   AND SA1.A1_XFLUIG IN ('P', 'F') " + CRLF
	cQry += "   AND SA1.D_E_L_E_T_ = ' ' " + CRLF
	cQry += " ORDER BY SA1.A1_COD, SA1.A1_LOJA "

	DbUseArea(.T., "TOPCONN", TcGenQry(,, cQry), cAlias, .F., .T.)

	DbSelectArea("SA1")

	While !(cAlias)->(Eof())

		SA1->(DbGoTo((cAlias)->RECSA1))

		aAdd(aLote  , MontaCli())
		aAdd(aRecnos, (cAlias)->RECSA1)

		(cAlias)->(DbSkip())

		// Lote cheio, ou acabaram os clientes: envia
		If Len(aLote) >= nLote .Or. (cAlias)->(Eof())
			If EnviaLote(aLote, aRecnos)
				nOk += Len(aLote)
			Else
				nErro += Len(aLote)
			EndIf
			aLote   := {}
			aRecnos := {}
		EndIf

	EndDo

	(cAlias)->(DbCloseArea())

	cResumo := "Clientes enviados ao Fluig: " + cValToChar(nOk) + CRLF + ;
	           "Clientes com falha no envio: " + cValToChar(nErro)

	ConOut("[GLHSAP09] Fim: " + StrTran(cResumo, CRLF, " | "))

Return cResumo

/*
MontaCli - monta o objeto JSON do cliente posicionado na SA1
*/
Static Function MontaCli()

	Local oCli  := JsonObject():New()
	Local oEnd  := JsonObject():New()
	Local oCont := JsonObject():New()
	Local dCad  := CtoD("")

	oCli["codigo"]            := AllTrim(SA1->A1_COD)
	oCli["loja"]              := AllTrim(SA1->A1_LOJA)
	oCli["razaoSocial"]       := AllTrim(SA1->A1_NOME)
	oCli["nomeFantasia"]      := AllTrim(SA1->A1_NREDUZ)
	oCli["tipoPessoa"]        := AllTrim(SA1->A1_PESSOA)
	oCli["cnpj"]              := AllTrim(SA1->A1_CGC)
	oCli["inscricaoEstadual"] := AllTrim(SA1->A1_INSCR)

	oEnd["logradouro"]      := AllTrim(SA1->A1_END)
	oEnd["bairro"]          := AllTrim(SA1->A1_BAIRRO)
	oEnd["municipio"]       := AllTrim(SA1->A1_MUN)
	oEnd["codigoMunicipio"] := AllTrim(SA1->A1_COD_MUN)
	oEnd["uf"]              := AllTrim(SA1->A1_EST)
	oEnd["cep"]             := AllTrim(SA1->A1_CEP)
	oCli["endereco"]        := oEnd

	oCont["telefone"] := SoDigitos(AllTrim(SA1->A1_DDD) + AllTrim(SA1->A1_TEL))
	oCont["email"]    := AllTrim(SA1->A1_EMAIL)
	oCli["contato"]   := oCont

	If SA1->(FieldPos("A1_DTCAD")) > 0
		dCad := SA1->A1_DTCAD
	EndIf
	oCli["dataCadastro"] := IIf(Empty(dCad), "", Transform(DtoS(dCad), "@R 9999-99-99"))

Return oCli

/*
EnviaLote - faz o POST de um lote no Fluig e atualiza cada cliente
Retorno: .T. o Fluig recebeu / .F. falhou
*/
Static Function EnviaLote(aLote, aRecnos)

	Local cUrl      := AllTrim(SuperGetMV("MV_XFLGURL", .F., ""))
	Local cPath     := AllTrim(SuperGetMV("MV_XFLGPTH", .F., ""))
	Local cUsuario  := AllTrim(SuperGetMV("MV_XFLGUSR", .F., ""))
	Local cSenha    := AllTrim(SuperGetMV("MV_XFLGPSW", .F., ""))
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

	oBody["clientes"] := aLote
	cBody := EncodeUTF8(oBody:ToJson())

	// >>> BREAKPOINT: confira o cBody (JSON que vai para o Fluig)
	ConOut("[GLHSAP09] Lote com " + cValToChar(Len(aLote)) + " cliente(s) - JSON: " + Left(cBody, 1000))

	If Empty(cUrl) .Or. Empty(cPath)
		cMsg := "Parametros MV_XFLGURL / MV_XFLGPTH (endereco do Fluig) nao configurados."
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

	// ---------- Atualiza cada cliente do lote ----------
	AtuClientes(aRecnos, aLote, lRet, cMsg, IIf(Empty(cResp), cErroPost, DecodeUTF8Safe(cResp)))

Return lRet

/*
AtuClientes - grava o A1_XFLUIG e o log (ZZL) de cada cliente do lote
*/
Static Function AtuClientes(aRecnos, aLote, lOk, cMsg, cResposta)

	Local aArea  := GetArea()
	Local cChave := ""
	Local nI    := 0

	DbSelectArea("SA1")

	For nI := 1 To Len(aRecnos)

		SA1->(DbGoTo(aRecnos[nI]))

		RecLock("SA1", .F.)
			SA1->A1_XFLUIG := IIf(lOk, "E", "F")
		SA1->(MsUnlock())

		// Chave do log: código + loja
		cChave := SA1->A1_COD + SA1->A1_LOJA

		// Recebido = pendente (3), aguardando a aprovação; falha = erro (2)
		U_GLH07LOG(EVENTO_CLI, IIf(lOk, "3", "2"), cMsg, "SA1", SA1->A1_FILIAL, cChave, aRecnos[nI], ;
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
