#Include 'Protheus.ch'
#Include 'Topconn.ch'
#Include 'TbiConn.ch'

/***********************************************************************
Autor: Nicolas B Fernandes
Data: 03/12/2026
Uso: Glovis
Tipo: Job
Rotina: Financeiro
Função: GLHSAP03
Info: Envia os documentos da TOTVS_IF_SAP_DOC_SEND para a API da
      Glovis/SAP (Interface 07 - Posted Docs) e grava o retorno.
      Cada envio gera um log na ZZL (evento 01 - API Doc Send).
************************************************************************/

/*
+-------------------        GLHSAP03      -------------------------+
| Envia os documentos da tabela TOTVS_IF_SAP_DOC_SEND               |
| (banco PROTHEUS_SAP_EAI) para a API da Glovis/SAP                 |
| (Interface 07 - TOTVS Posted Docs - TOTVS to SAP).                |
|                                                                    |
| Para debugar no TDS: rode U_GLHSAP03 direto (ele abre o ambiente  |
| sozinho). Os pontos bons de breakpoint estao marcados com         |
| ">>> BREAKPOINT".                                                  |
|                                                                    |
| Como funciona:                                                     |
|  - Le as linhas com E_RESULT vazio (ainda nao enviadas).          |
|  - Agrupa por IFNUM: cada documento vai em UM POST, com todas     |
|    as suas linhas (IFITM) dentro do array T_DATA.                 |
|  - Le o retorno da API (E_RETURN / E_MESSAGE).                    |
|  - Grava E_RESULT e E_MESSAGE nas linhas do documento:            |
|      E_RESULT = 'S' -> enviado com sucesso                        |
|      E_RESULT = 'E' -> deu erro (para reenviar, limpe o E_RESULT) |
|                                                                    |
| Parametros (SX6) - se nao existirem, usa o valor padrao:          |
|  MV_XSAPURL - URL base da API                                      |
|  MV_XSAPPTH - caminho (path) do servico                            |
|  MV_XSAPUSR - usuario da API (Basic Auth)                          |
|  MV_XSAPPSW - senha da API (Basic Auth)                            |
|                                                                    |
| Requisito: os bancos PROTHEUS_SAP e PROTHEUS_SAP_EAI precisam     |
| estar na MESMA instancia do SQL Server e o usuario do DBAccess    |
| precisa ter permissao de SELECT/UPDATE no PROTHEUS_SAP_EAI.       |
+--------------------------------------------------------------------+
*/

#Define TAB_IF    "PROTHEUS_SAP_EAI.dbo.TOTVS_IF_SAP_DOC_SEND"
#Define RET_OK    "S"                 // valor de E_RETURN que a API devolve quando deu certo

/*
GLHSAP03 - JOB: envia todos os documentos pendentes e grava o retorno
*/
User Function GLHSAP03(aParam)

	Local cEmpresa   := "01"     // Empresa (usado se nao vier do Schedule)
	Local cFilialEmp := "01"     // Filial  (usado se nao vier do Schedule)
	Local lAbriuAmb  := .F.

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

	// Impede que duas execucoes rodem ao mesmo tempo
	If !LockByName("GLHSAP03", .F., .F.)
		ConOut("[GLHSAP03] Ja existe uma execucao em andamento. Saindo.")
	Else
		Processa003()
		UnLockByName("GLHSAP03", .F., .F.)
	EndIf

	If lAbriuAmb
		RpcClearEnv()
	EndIf

Return

/*
Processa003 - busca os documentos pendentes e envia um por vez
*/
Static Function Processa003()

	Local aDocs   := {}
	Local nI      := 0
	Local nOk     := 0
	Local nErro   := 0
	Local cResumo := ""

	ConOut("[GLHSAP03] Inicio: " + DtoC(Date()) + " " + Time())

	// 1) Quais documentos (IFNUM) vao ser enviados
	aDocs := BuscaDocs()
	ConOut("[GLHSAP03] Documentos encontrados: " + cValToChar(Len(aDocs)))

	// 2) Envia um documento por vez
	For nI := 1 To Len(aDocs)
		If EnviaDoc(aDocs[nI])
			nOk++
		Else
			nErro++
		EndIf
	Next nI

	cResumo := "Documentos: " + cValToChar(Len(aDocs)) + ;
	           " - Enviados: " + cValToChar(nOk) + ;
	           " - Com erro: " + cValToChar(nErro)

	ConOut("[GLHSAP03] Fim: " + DtoC(Date()) + " " + Time() + " - " + cResumo)

Return

/*
BuscaDocs - devolve a lista de IFNUM pendentes (E_RESULT vazio)
*/
Static Function BuscaDocs()

	Local aRet   := {}
	Local cQry   := ""
	Local cAlias := GetNextAlias()

	cQry := "SELECT DISTINCT IFNUM FROM " + TAB_IF + " "
	cQry += "WHERE ISNULL(E_RESULT, '') = '' "
	cQry += "ORDER BY IFNUM "

	DbUseArea(.T., "TOPCONN", TcGenQry(,, cQry), cAlias, .F., .T.)

	While !(cAlias)->(Eof())
		aAdd(aRet, AllTrim((cAlias)->IFNUM))
		(cAlias)->(DbSkip())
	EndDo

	(cAlias)->(DbCloseArea())

Return aRet

/*
EnviaDoc - monta o JSON de UM documento (IFNUM), faz o POST
e grava o retorno na tabela de interface
*/
Static Function EnviaDoc(cIfNum)

	Local cUrl     := AllTrim(SuperGetMV("MV_XSAPURL", .F., "https://10.120.20.28:15543"))
	Local cPath    := AllTrim(SuperGetMV("MV_XSAPPTH", .F., "/gbl/v1/totvs/doc_send"))
	Local cUsuario := AllTrim(SuperGetMV("MV_XSAPUSR", .F., "TOTVS_API"))
	Local cSenha   := AllTrim(SuperGetMV("MV_XSAPPSW", .F., "m94VAyd,L@6sxdU"))   // TODO: senha chumbada so para teste - criar o MV_XSAPPSW e tirar daqui
	Local aCampos  := CamposAPI()
	Local cQry     := ""
	Local cAlias   := GetNextAlias()
	Local oBody    := JsonObject():New()
	Local oResp    := JsonObject():New()
	Local aItens   := {}
	Local oItem    := Nil
	Local nI       := 0
	Local cBody    := ""
	Local cResp    := ""
	Local cResult  := ""
	Local cMsg     := ""
	Local cHttp    := ""
	Local cErroPost:= ""
	Local lPost    := .F.
	Local lRet     := .F.
	Local oRest    := Nil
	Local aHeader  := {}

	ConOut("[GLHSAP03] " + cIfNum + " - URL: " + cUrl + cPath + " - Usuario: " + cUsuario)

	// ---------- 1) Le as linhas do documento ----------
	// Todos os campos ja saem do SQL como texto, no formato que a API espera
	cQry := "SELECT " + CRLF
	For nI := 1 To Len(aCampos)
		cQry += "  " + aCampos[nI][2] + " AS " + aCampos[nI][1] + IIf(nI < Len(aCampos), ",", "") + CRLF
	Next nI
	cQry += "FROM " + TAB_IF + " " + CRLF
	cQry += "WHERE IFNUM = '" + cIfNum + "' " + CRLF
	cQry += "  AND ISNULL(E_RESULT, '') = '' " + CRLF
	cQry += "ORDER BY IFITM "

	// >>> BREAKPOINT: confira a cQry (pode copiar e rodar no SQL)
	DbUseArea(.T., "TOPCONN", TcGenQry(,, cQry), cAlias, .F., .T.)

	// ---------- 2) Monta o JSON: { "T_DATA": [ {...}, {...} ] } ----------
	While !(cAlias)->(Eof())
		oItem := JsonObject():New()
		For nI := 1 To Len(aCampos)
			oItem[aCampos[nI][1]] := AllTrim((cAlias)->(FieldGet(FieldPos(aCampos[nI][1]))))
		Next nI
		aAdd(aItens, oItem)
		(cAlias)->(DbSkip())
	EndDo

	(cAlias)->(DbCloseArea())

	If Len(aItens) == 0
		ConOut("[GLHSAP03] " + cIfNum + " - nenhuma linha encontrada.")
		Return .T.   // outra execucao ja enviou esse documento
	EndIf

	oBody["T_DATA"] := aItens
	cBody := EncodeUTF8(oBody:ToJson())

	// >>> BREAKPOINT: confira o cBody (JSON que vai para a API)
	ConOut("[GLHSAP03] " + cIfNum + " - JSON: " + Left(cBody, 1000))

	// ---------- 3) Confere a senha antes de chamar ----------
	If Empty(cSenha)
		cMsg := "Parametro MV_XSAPPSW (senha da API) nao configurado."
		ConOut("[GLHSAP03] " + cIfNum + " - " + cMsg)
		GravaRet(cIfNum, "E", cMsg)
		GravaLog(cIfNum, .F., cMsg, cBody, "")
		Return .F.
	EndIf

	// ---------- 4) POST na API ----------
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
	ConOut("[GLHSAP03] " + cIfNum + " - linhas: " + cValToChar(Len(aItens)) + ;
	       " - POST: " + IIf(lPost, "OK", "FALHOU") + " - HTTP: " + cHttp)
	ConOut("[GLHSAP03] " + cIfNum + " - resposta: " + IIf(Empty(cResp), "(vazia)", Left(cResp, 500)))
	If !Empty(cErroPost)
		ConOut("[GLHSAP03] " + cIfNum + " - erro: " + cErroPost)
	EndIf

	// ---------- 5) Le o retorno { "E_RETURN": "", "E_MESSAGE": "" } ----------
	If !Empty(cResp) .And. ValType(oResp:FromJson(cResp)) == "U"
		// A planilha chama o campo de E_RETURN no exemplo e E_RESULT na especificacao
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

	// ---------- 6) Decide se deu certo ----------
	If !lPost .And. Empty(cResult)
		// Falha de comunicacao (sem resposta valida da API)
		cResult := "E"
		cMsg    := "Falha no POST (HTTP " + cHttp + "): " + cErroPost
		lRet    := .F.
	ElseIf Upper(AllTrim(cResult)) == RET_OK
		lRet := .T.
	Else
		If Empty(cResult)
			cResult := "E"
		EndIf
		lRet := .F.
	EndIf

	ConOut("[GLHSAP03] " + cIfNum + " - resultado: " + IIf(lRet, "SUCESSO", "ERRO") + ;
	       " - E_RETURN: " + cResult + " - E_MESSAGE: " + cMsg)

	// ---------- 7) Grava o resultado na tabela ----------
	GravaRet(cIfNum, cResult, cMsg)

	// ---------- 8) Grava o log na ZZL ----------
	GravaLog(cIfNum, lRet, ;
	         IIf(lRet, "Enviado com sucesso", "HTTP " + cHttp + " - " + DecodeUTF8Safe(cMsg)), ;
	         cBody, IIf(Empty(cResp), cErroPost, DecodeUTF8Safe(cResp)))

Return lRet

/*
GravaRet - atualiza E_RESULT, E_MESSAGE e data/hora
em todas as linhas do documento
*/
Static Function GravaRet(cIfNum, cResult, cMsg)

	Local cSql := ""

	// Tira aspas simples (quebrariam o UPDATE) e respeita o tamanho do campo
	cMsg    := Left(StrTran(AllTrim(DecodeUTF8Safe(cMsg)), "'", "''"), 100)
	cResult := Left(StrTran(AllTrim(cResult), "'", ""), 1)
	If Empty(cResult)
		cResult := "E"   // nunca deixa vazio, senao o documento volta como pendente
	EndIf

	cSql := "UPDATE " + TAB_IF + " SET " + ;
	        "  E_RESULT  = '" + cResult + "', " + ;
	        "  E_MESSAGE = '" + cMsg    + "', " + ;
	        "  LASTDATE  = CAST(GETDATE() AS DATE), " + ;
	        "  LASTTIME  = REPLACE(CONVERT(VARCHAR(8), GETDATE(), 108), ':', '') " + ;
	        "WHERE IFNUM = '" + cIfNum + "' " + ;
	        "  AND ISNULL(E_RESULT, '') = '' "

	If TcSqlExec(cSql) < 0
		ConOut("[GLHSAP03] " + cIfNum + " - ERRO ao gravar retorno: " + TcSqlError())
	EndIf

Return

/*
GravaLog - grava o log do envio na ZZL (evento 01 - API Doc Send)
O IFNUM e 'TOT' + filial + ..., entao a filial vem logo depois do 'TOT'
*/
Static Function GravaLog(cIfNum, lOk, cMsg, cEnvio, cResposta)

	Local cFilOri := SubStr(cIfNum, 4, FWSizeFilial())

	U_GLH08LOG("01", IIf(lOk, "1", "2"), cMsg, "CT2", cFilOri, cIfNum, 0, ;
	           cEnvio, cResposta, "GLHSAP03")

Return

/*
DecodeUTF8Safe - a resposta vem em UTF-8; se nao der para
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
CamposAPI - lista dos campos do JSON (mesma ordem da aba API SAMPLE)
  [1] nome do campo no JSON
  [2] expressao SQL que le o campo da TOTVS_IF_SAP_DOC_SEND como texto

Datas   -> AAAAMMDD (CONVERT estilo 112)
Valores -> texto com ponto decimal (ex.: 1234.56)
*/
Static Function CamposAPI()

	Local aRet := {}

	aAdd(aRet, {"IFNUM"    , Txt("IFNUM")      })
	aAdd(aRet, {"IFITM"    , Txt("IFITM")      })
	aAdd(aRet, {"TASK"     , Txt("TASK")       })
	aAdd(aRet, {"BUKRS"    , Txt("BUKRS")      })
	aAdd(aRet, {"BELNR"    , Txt("BELNR")      })
	aAdd(aRet, {"GJAHR"    , Txt("GJAHR")      })
	aAdd(aRet, {"BUZEI"    , Txt("BUZEI")      })
	aAdd(aRet, {"BLART"    , Txt("BLART")      })
	aAdd(aRet, {"BLDAT"    , Txt("BLDAT")      })
	aAdd(aRet, {"BUDAT"    , Txt("BUDAT")      })
	aAdd(aRet, {"MONAT"    , Txt("MONAT")      })
	aAdd(aRet, {"CPUDT"    , Txt("CPUDT")      })
	aAdd(aRet, {"CPUTM"    , Txt("CPUTM")      })
	aAdd(aRet, {"XBLNR"    , Txt("XBLNR")      })
	aAdd(aRet, {"BKTXT"    , Txt("BKTXT")      })
	aAdd(aRet, {"WAERS"    , Txt("WAERS")      })
	aAdd(aRet, {"USERNAME" , Txt("USERNAME")   })
	aAdd(aRet, {"BRNCH"    , Txt("BRNCH")      })
	aAdd(aRet, {"BSCHL"    , Txt("BSCHL")      })
	aAdd(aRet, {"SHKZG"    , Txt("SHKZG")      })
	aAdd(aRet, {"FISTL"    , Txt("FISTL")      })
	aAdd(aRet, {"MWSKZ"    , Txt("MWSKZ")      })
	aAdd(aRet, {"DMBTR"    , Num("DMBTR")      })
	aAdd(aRet, {"WRBTR"    , Num("WRBTR")      })
	aAdd(aRet, {"ZUONR"    , Txt("ZUONR")      })
	aAdd(aRet, {"SGTXT"    , Txt("SGTXT")      })
	aAdd(aRet, {"KOSTL"    , Txt("KOSTL")      })
	aAdd(aRet, {"PRCTR"    , Txt("PRCTR")      })
	aAdd(aRet, {"KOART"    , Txt("KOART")      })
	aAdd(aRet, {"HKONT"    , Txt("HKONT")      })
	aAdd(aRet, {"PARTNER"  , Txt("KUNNR")      })   // na tabela o campo se chama KUNNR
	aAdd(aRet, {"ANLN1"    , Txt("ANLN1")      })
	aAdd(aRet, {"ZFBDT"    , Txt("ZFBDT")      })
	aAdd(aRet, {"ZTERM"    , Txt("ZTERM")      })
	aAdd(aRet, {"ZBD1T"    , Txt("ZBD1T")      })
	aAdd(aRet, {"ZLSCH"    , Txt("ZLSCH")      })
	aAdd(aRet, {"XREF1"    , Txt("XREF1")      })
	aAdd(aRet, {"XREF2"    , Txt("XREF2")      })
	aAdd(aRet, {"XREF3"    , Txt("XREF3")      })
	aAdd(aRet, {"ZLSPR"    , Txt("ZLSPR")      })
	aAdd(aRet, {"AUFNR"    , Txt("AUFNR")      })
	aAdd(aRet, {"WWSTC"    , Txt("WWSTC")      })
	aAdd(aRet, {"KNDNR"    , Txt("KNDNR")      })
	aAdd(aRet, {"WWKOS"    , Txt("WWKOS")      })
	aAdd(aRet, {"WWBLN"    , Txt("WWBLN")      })
	aAdd(aRet, {"WWPOD"    , Txt("WWPOD")      })
	aAdd(aRet, {"WWPOA"    , Txt("WWPOA")      })
	aAdd(aRet, {"WWVIN"    , Txt("WWVIN")      })
	aAdd(aRet, {"WWTRK"    , Txt("WWTRK")      })
	aAdd(aRet, {"STGRD"    , Txt("STGRD")      })
	aAdd(aRet, {"STBUD"    , Txt("STBUD")      })
	aAdd(aRet, {"BKTXT2"   , Txt("BKTXT2")     })
	aAdd(aRet, {"FILIAL"   , Txt("FILIAL")     })
	aAdd(aRet, {"DATA"     , Dat("[DATA]")     })
	aAdd(aRet, {"LOTE"     , Txt("LOTE")       })
	aAdd(aRet, {"SBLOTE"   , Txt("SBLOTE")     })
	aAdd(aRet, {"DOC"      , Txt("DOC")        })
	aAdd(aRet, {"ITEM"     , Txt("ITEM")       })
	aAdd(aRet, {"DC"       , Txt("DC")         })
	aAdd(aRet, {"TYPE"     , Txt("[TYPE]")     })
	aAdd(aRet, {"VALOR"    , Num("VALOR")      })
	aAdd(aRet, {"VALOR_LC" , Num("VALOR_LC")   })
	aAdd(aRet, {"DEBITO"   , Txt("DEBITO")     })
	aAdd(aRet, {"CREDIT"   , Txt("CREDIT")     })
	aAdd(aRet, {"CCUSTO"   , Txt("CCUSTO")     })
	aAdd(aRet, {"HIST"     , Txt("HIST")       })
	aAdd(aRet, {"MOEDA"    , Txt("MOEDA")      })
	aAdd(aRet, {"CODBAR"   , Txt("CODBAR")     })
	aAdd(aRet, {"CODCLI"   , Txt("CODCLI")     })
	aAdd(aRet, {"ZZLOJC"   , Txt("ZZLOJC")     })
	aAdd(aRet, {"CODFOR"   , Txt("CODFOR")     })
	aAdd(aRet, {"ZZLOJF"   , Txt("ZZLOJF")     })
	aAdd(aRet, {"DUEDATE"  , Dat("DUEDATE")    })
	aAdd(aRet, {"DOCDATE"  , Dat("DOCDATE")    })
	aAdd(aRet, {"STATUS"   , Txt("[STATUS]")   })
	aAdd(aRet, {"XFLUIGNUM", Txt("XFLUIGNUM")  })
	aAdd(aRet, {"CT2_KEY"  , Txt("CT2_KEY")    })
	aAdd(aRet, {"LASTDATE" , Dat("LASTDATE")   })
	aAdd(aRet, {"LASTTIME" , Txt("LASTTIME")   })

Return aRet

// Campo texto: nulo vira vazio
Static Function Txt(cCampo)
Return "ISNULL(CAST(" + cCampo + " AS VARCHAR(200)), '')"

// Campo de valor: texto com ponto decimal
Static Function Num(cCampo)
Return "ISNULL(CONVERT(VARCHAR(30), CAST(" + cCampo + " AS DECIMAL(16,2))), '')"

// Campo de data (tipo DATE ou texto AAAAMMDD): sai como AAAAMMDD
Static Function Dat(cCampo)
Return "ISNULL(CONVERT(VARCHAR(8), TRY_CONVERT(DATE, " + cCampo + ", 112), 112), '')"

/*
SchedDef - permite cadastrar a rotina no Schedule do Protheus (SIGACFG)
*/
Static Function SchedDef()

	Local aParam := {}

	// Tipo "P" = Processo, sem pergunte (SX1), sem alias, sem ordem
	aParam := {"P", "PARAMDEF", "", {}, ""}

Return aParam
