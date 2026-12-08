#Include 'Protheus.ch'

/***********************************************************************
Autor: Nicolas B Fernandes
Data: 03/12/2026
Uso: Glovis
Tipo: Job
Rotina: Financeiro
Função: GLHSAP04
Info: Lê a TOTVS_IF_RC_DOC_FOR_APPROVAL e grava os títulos a receber
      (SE1 - FINA040) e a pagar (SE2 - FINA050).
      Cada título gera um log na ZZL (evento 02 - Criar Receber ou
      03 - Criar Pagar).
Parâmetros (SX6, tipo Caractere):
      MV_XAPRTAB - tabela de leitura (opcional; padrão
                   PROTHEUS_SAP_EAI.dbo.TOTVS_IF_RC_DOC_FOR_APPROVAL)
      MV_XAPRNTR - natureza dos títulos a receber (SE1) - obrigatório
      MV_XAPRNTP - natureza dos títulos a pagar (SE2) - obrigatório
      MV_XAPRBCO - banco dos títulos de adiantamento (RA e PA)
      MV_XAPRAGE - agência desse banco
      MV_XAPRCTA - conta desse banco
                   (os três de banco são obrigatórios só para RA/PA
                   e precisam existir juntos na SA6)
************************************************************************/

/*
+-------------------        GLHSAP04      -------------------------+
| Gravacao generica de titulos a receber (SE1) e a pagar (SE2).     |
|                                                                    |
| Como funciona:                                                     |
|  - GrvTitRec() grava um titulo a receber pela rotina padrao       |
|    FINA040 (MsExecAuto).                                           |
|  - GrvTitPag() grava um titulo a pagar pela rotina padrao         |
|    FINA050 (MsExecAuto).                                           |
|  - As duas recebem os dados num array simples, conferem se o      |
|    cliente/fornecedor e a natureza existem, e devolvem o erro     |
|    em texto quando a gravacao falha.                               |
|  - Nao tem nada fixo de cliente: usa so campos padrao TOTVS,      |
|    entao funciona em qualquer base Protheus.                       |
|                                                                    |
| Rotinas:                                                           |
|  - U_GLHSAP04 : job que le a TOTVS_IF_RC_DOC_FOR_APPROVAL e grava |
|                 os titulos (PREPARADO, ainda nao testado).        |
|  - U_JGLHSAP04 : grava DADOS DE TESTE (rodar pelo menu/formulas).  |
|                                                                    |
| Parametros (SX6) do job - se nao existirem, usa o valor padrao:   |
|  MV_XAPRTAB - tabela de leitura                                    |
|  MV_XAPRNTR - natureza dos titulos a receber (sem padrao)          |
|  MV_XAPRNTP - natureza dos titulos a pagar   (sem padrao)          |
|  MV_XAPRBCO / MV_XAPRAGE / MV_XAPRCTA - banco, agencia e conta     |
|               usados nos titulos RA (receber) e PA (pagar)         |
|                                                                    |
| Controle do que ja foi lido (coluna STATUS da tabela):            |
|  vazio = pendente | 'S' = titulo gravado | 'E' = erro              |
|  Para reprocessar uma linha com erro, volte o STATUS para vazio.  |
|                                                                    |
| Chave do titulo: vem do campo CT2_KEY da tabela, no formato        |
|  REC: E1_FILIAL+E1_CLIENTE+E1_LOJA+E1_PREFIXO+E1_NUM+E1_PARCELA+   |
|       E1_TIPO                                                      |
|  PAY: E2_FILIAL+E2_PREFIXO+E2_NUM+E2_PARCELA+E2_TIPO+E2_FORNECE+   |
|       E2_LOJA                                                      |
+--------------------------------------------------------------------+
*/

#Define TAB_APR "PROTHEUS_SAP_EAI.dbo.TOTVS_IF_RC_DOC_FOR_APPROVAL"

User Function JGLHSAP04()

	Local aRec  := {}
	Local aPag  := {}
	Local cErro := ""
	Local cMsg  := ""
	Local lAbriuAmb := .F.

	// Rodando direto pelo SmartClient (sem entrar no Protheus) o
	// ambiente nao esta aberto: abre na empresa 01 / filial 01
	If Select("SX2") == 0
		RpcSetType(3)
		RpcSetEnv("01", "01")
		lAbriuAmb := .T.
	EndIf

	// ----------------------------------------------------------------
	// DADOS DE TESTE - codigos que existem na base protheus_sap
	// ----------------------------------------------------------------
	aRec := { ;
		{"E1_PREFIXO", "TST"                }, ;
		{"E1_NUM"    , "000000001"          }, ;
		{"E1_PARCELA", " "                  }, ;
		{"E1_TIPO"   , "DP"                 }, ;
		{"E1_NATUREZ", "IRF"                }, ;
		{"E1_CLIENTE", "000001"             }, ;
		{"E1_LOJA"   , "01"                 }, ;
		{"E1_EMISSAO", dDataBase            }, ;
		{"E1_VENCTO" , dDataBase + 30       }, ;
		{"E1_VALOR"  , 100.00               }, ;
		{"E1_MOEDA"  , 1                    }, ;
		{"E1_HIST"   , "TESTE GLHSAP04J"     }  ;
	}

	aPag := { ;
		{"E2_PREFIXO", "TST"                }, ;
		{"E2_NUM"    , "000000001"          }, ;
		{"E2_PARCELA", " "                  }, ;
		{"E2_TIPO"   , "DP"                 }, ;
		{"E2_NATUREZ", "IRF"                }, ;
		{"E2_FORNECE", "000010"             }, ;
		{"E2_LOJA"   , "01"                 }, ;
		{"E2_EMISSAO", dDataBase            }, ;
		{"E2_VENCTO" , dDataBase + 30       }, ;
		{"E2_VALOR"  , 200.00               }, ;
		{"E2_MOEDA"  , 1                    }, ;
		{"E2_HIST"   , "TESTE GLHSAP04J"     }  ;
	}

	// ---------- Contas a receber ----------
	cErro := ""
	If GrvTitRec(aRec, @cErro)
		cMsg += "SE1 - titulo a receber gravado." + CRLF
	Else
		cMsg += "SE1 - ERRO: " + cErro + CRLF
	EndIf

	// ---------- Contas a pagar ----------
	cErro := ""
	If GrvTitPag(aPag, @cErro)
		cMsg += "SE2 - titulo a pagar gravado." + CRLF
	Else
		cMsg += "SE2 - ERRO: " + cErro + CRLF
	EndIf

	ConOut("[GLHSAP04J] " + StrTran(cMsg, CRLF, " | "))
	MsgInfo(cMsg, "GLHSAP04J")

	If lAbriuAmb
		RpcClearEnv()
	EndIf

Return

/*
GLHSAP04 - Job: le a tabela de APPROVAL e grava os titulos
Pode rodar pelo Schedule (empresa/filial chegam no aParam)
*/
User Function GLHSAP04(aParam)

	Local cEmpresa   := "01"     // Empresa (usado se nao vier do Schedule)
	Local cFilialEmp := "01"     // Filial  (usado se nao vier do Schedule)
	Local lAbriuAmb  := .F.
	Local aLinhas    := {}
	Local aDados     := {}
	Local cErro      := ""
	Local lOk        := .F.
	Local nI         := 0
	Local nOk        := 0
	Local nErro      := 0
	Local cTabTit    := ""
	Local nRecTit    := 0
	Local aEnvio     := {}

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

	// Impede que duas execucoes do job rodem ao mesmo tempo
	If !LockByName("GLHSAP04", .F., .F.)
		ConOut("[GLHSAP04] Ja existe uma execucao em andamento. Saindo.")
		If lAbriuAmb
			RpcClearEnv()
		EndIf
		Return
	EndIf

	ConOut("[GLHSAP04] Inicio: " + DtoC(Date()) + " " + Time())

	// 1) Linhas pendentes da tabela de APPROVAL
	aLinhas := LeAprov()
	ConOut("[GLHSAP04] Linhas pendentes: " + cValToChar(Len(aLinhas)))

	// 2) Grava um titulo por linha
	For nI := 1 To Len(aLinhas)

		cErro := ""

		If aLinhas[nI][3] == "REC"
			aDados := MapeiaSE1(aLinhas[nI], @cErro)
			lOk    := Empty(cErro) .And. GrvTitRec(aDados, @cErro)
		Else
			aDados := MapeiaSE2(aLinhas[nI], @cErro)
			lOk    := Empty(cErro) .And. GrvTitPag(aDados, @cErro)
		EndIf

		If lOk
			nOk++
			MarcaAprov(aLinhas[nI][1], aLinhas[nI][2], "S")
		Else
			nErro++
			MarcaAprov(aLinhas[nI][1], aLinhas[nI][2], "E")
			ConOut("[GLHSAP04] ERRO " + aLinhas[nI][1] + "/" + aLinhas[nI][2] + ": " + cErro)
		EndIf

		// Log na ZZL: 02 = Criar Receber / 03 = Criar Pagar
		cTabTit := IIf(aLinhas[nI][3] == "REC", "SE1", "SE2")
		nRecTit := IIf(lOk, (cTabTit)->(Recno()), 0)   // depois da inclusao a tabela fica no titulo novo

		// O que foi enviado: linha da APPROVAL + campos do titulo
		aEnvio := {{"IFNUM", aLinhas[nI][1]}, {"IFITM", aLinhas[nI][2]}}
		aEval(aDados, {|x| aAdd(aEnvio, x)})

		U_GLH08LOG(IIf(cTabTit == "SE1", "02", "03"), IIf(lOk, "1", "2"), ;
		           IIf(lOk, "Titulo gravado com sucesso", cErro), ;
		           cTabTit, xFilial(cTabTit), aLinhas[nI][4], nRecTit, ;
		           aEnvio, ;
		           IIf(lOk, "Titulo gravado com sucesso", cErro), "GLHSAP04")

	Next nI

	ConOut("[GLHSAP04] Fim: " + DtoC(Date()) + " " + Time() + ;
	       " - Gravados: " + cValToChar(nOk) + " - Com erro: " + cValToChar(nErro))

	UnLockByName("GLHSAP04", .F., .F.)

	If lAbriuAmb
		RpcClearEnv()
	EndIf

Return

/*
LeAprov - le as linhas pendentes da tabela de APPROVAL
Cada linha vira um array, na ordem do SELECT:
 [1] IFNUM    [2] IFITM    [3] TYPE     [4] CT2_KEY  [5] CODCLI
 [6] ZZLOJC   [7] CODFOR   [8] ZZLOJF   [9] VALOR    [10] DUEDATE
 [11] DOCDATE [12] HIST    [13] MOEDA   [14] CODBAR
*/
Static Function LeAprov()

	Local cTabela := AllTrim(SuperGetMV("MV_XAPRTAB", .F., TAB_APR))
	Local cQry    := ""
	Local cAlias  := GetNextAlias()
	Local aRet    := {}

	cQry := "SELECT " + CRLF
	cQry += "  IFNUM   = LTRIM(RTRIM(IFNUM)), " + CRLF
	cQry += "  IFITM   = LTRIM(RTRIM(IFITM)), " + CRLF
	cQry += "  TIPO    = LTRIM(RTRIM([TYPE])), " + CRLF
	// Sem LTRIM: a chave comeca pela filial, que pode ser em branco
	cQry += "  CT2KEY  = ISNULL(RTRIM(CT2_KEY), ''), " + CRLF
	cQry += "  CODCLI  = ISNULL(LTRIM(RTRIM(CODCLI)), ''), " + CRLF
	cQry += "  ZZLOJC  = ISNULL(LTRIM(RTRIM(ZZLOJC)), ''), " + CRLF
	cQry += "  CODFOR  = ISNULL(LTRIM(RTRIM(CODFOR)), ''), " + CRLF
	cQry += "  ZZLOJF  = ISNULL(LTRIM(RTRIM(ZZLOJF)), ''), " + CRLF
	cQry += "  VALOR   = ISNULL(VALOR, 0), " + CRLF
	cQry += "  DUEDATE = ISNULL(CONVERT(VARCHAR(8), DUEDATE, 112), ''), " + CRLF
	cQry += "  DOCDATE = ISNULL(CONVERT(VARCHAR(8), DOCDATE, 112), ''), " + CRLF
	cQry += "  HIST    = ISNULL(LTRIM(RTRIM(HIST)), ''), " + CRLF
	cQry += "  MOEDA   = ISNULL(LTRIM(RTRIM(MOEDA)), ''), " + CRLF
	cQry += "  CODBAR  = ISNULL(LTRIM(RTRIM(CODBAR)), '') " + CRLF
	cQry += "FROM " + cTabela + " " + CRLF
	cQry += "WHERE ISNULL([STATUS], '') = '' " + CRLF
	// VERIFICAR: um titulo por documento. O lado do cliente/fornecedor
	// e o debito no receber (DC = 1) e o credito no pagar (DC = 2)
	cQry += "  AND ISNULL(CT2_KEY, '') <> '' " + CRLF
	cQry += "  AND ( ([TYPE] = 'REC' AND DC = '1') " + CRLF
	cQry += "     OR ([TYPE] = 'PAY' AND DC = '2') ) " + CRLF
	cQry += "ORDER BY IFNUM, IFITM "

	DbUseArea(.T., "TOPCONN", TcGenQry(,, cQry), cAlias, .F., .T.)

	While !(cAlias)->(Eof())
		aAdd(aRet, { ;
			(cAlias)->IFNUM  , (cAlias)->IFITM  , (cAlias)->TIPO   , (cAlias)->CT2KEY , ;
			(cAlias)->CODCLI , (cAlias)->ZZLOJC , (cAlias)->CODFOR , (cAlias)->ZZLOJF , ;
			(cAlias)->VALOR  , (cAlias)->DUEDATE, (cAlias)->DOCDATE, (cAlias)->HIST   , ;
			(cAlias)->MOEDA  , (cAlias)->CODBAR  ;
		})
		(cAlias)->(DbSkip())
	EndDo

	(cAlias)->(DbCloseArea())

Return aRet

/*
MapeiaSE1 - monta os dados do titulo a receber a partir de uma linha
*/
Static Function MapeiaSE1(aLin, cErro)

	Local aDados   := {}
	Local cNaturez := AllTrim(SuperGetMV("MV_XAPRNTR", .F., ""))
	Local aChave   := {}

	If Empty(cNaturez)
		cErro := "Parametro MV_XAPRNTR (natureza a receber) nao preenchido."
		Return aDados
	EndIf

	// E1_FILIAL+E1_CLIENTE+E1_LOJA+E1_PREFIXO+E1_NUM+E1_PARCELA+E1_TIPO
	aChave := QuebraChave(aLin[4], {"E1_FILIAL", "E1_CLIENTE", "E1_LOJA", "E1_PREFIXO", ;
	                                "E1_NUM", "E1_PARCELA", "E1_TIPO"}, @cErro)
	If !Empty(cErro)
		Return {}
	EndIf

	If aChave[1] <> xFilial("SE1")
		cErro := "Filial da chave (" + aChave[1] + ") diferente da filial do job (" + xFilial("SE1") + ")."
		Return {}
	EndIf

	aDados := { ;
		{"E1_PREFIXO", aChave[4]                                   }, ;
		{"E1_NUM"    , aChave[5]                                   }, ;
		{"E1_PARCELA", aChave[6]                                   }, ;
		{"E1_TIPO"   , aChave[7]                                   }, ;
		{"E1_NATUREZ", cNaturez                                    }, ;
		{"E1_CLIENTE", aChave[2]                                   }, ;
		{"E1_LOJA"   , aChave[3]                                   }, ;
		{"E1_EMISSAO", DataAprov(aLin[11], dDataBase)              }, ;
		{"E1_VENCTO" , DataAprov(aLin[10], dDataBase)              }, ;
		{"E1_VALOR"  , aLin[9]                                     }, ;
		{"E1_MOEDA"  , MoedaAprov(aLin[13])                        }, ;
		{"E1_HIST"   , Left(aLin[12], TamSX3("E1_HIST")[1])        }  ;
	}

Return aDados

/*
MapeiaSE2 - monta os dados do titulo a pagar a partir de uma linha
*/
Static Function MapeiaSE2(aLin, cErro)

	Local aDados   := {}
	Local cNaturez := AllTrim(SuperGetMV("MV_XAPRNTP", .F., ""))
	Local aChave   := {}

	If Empty(cNaturez)
		cErro := "Parametro MV_XAPRNTP (natureza a pagar) nao preenchido."
		Return aDados
	EndIf

	// E2_FILIAL+E2_PREFIXO+E2_NUM+E2_PARCELA+E2_TIPO+E2_FORNECE+E2_LOJA
	aChave := QuebraChave(aLin[4], {"E2_FILIAL", "E2_PREFIXO", "E2_NUM", "E2_PARCELA", ;
	                                "E2_TIPO", "E2_FORNECE", "E2_LOJA"}, @cErro)
	If !Empty(cErro)
		Return {}
	EndIf

	If aChave[1] <> xFilial("SE2")
		cErro := "Filial da chave (" + aChave[1] + ") diferente da filial do job (" + xFilial("SE2") + ")."
		Return {}
	EndIf

	aDados := { ;
		{"E2_PREFIXO", aChave[2]                                   }, ;
		{"E2_NUM"    , aChave[3]                                   }, ;
		{"E2_PARCELA", aChave[4]                                   }, ;
		{"E2_TIPO"   , aChave[5]                                   }, ;
		{"E2_NATUREZ", cNaturez                                    }, ;
		{"E2_FORNECE", aChave[6]                                   }, ;
		{"E2_LOJA"   , aChave[7]                                   }, ;
		{"E2_EMISSAO", DataAprov(aLin[11], dDataBase)              }, ;
		{"E2_VENCTO" , DataAprov(aLin[10], dDataBase)              }, ;
		{"E2_VALOR"  , aLin[9]                                     }, ;
		{"E2_MOEDA"  , MoedaAprov(aLin[13])                        }, ;
		{"E2_HIST"   , Left(aLin[12], TamSX3("E2_HIST")[1])        }  ;
	}

	// Codigo de barras, se veio
	If !Empty(aLin[14])
		aAdd(aDados, {"E2_CODBAR", aLin[14]})
	EndIf

Return aDados

/*
QuebraChave - separa a chave (CT2_KEY) nos campos informados,
usando o tamanho de cada campo no dicionario (SX3). Assim funciona
em qualquer base, mesmo com tamanhos de campo diferentes.
*/
Static Function QuebraChave(cChave, aCampos, cErro)

	Local aRet    := {}
	Local nPos    := 1
	Local nTam    := 0
	Local nTotal  := 0
	Local nI      := 0

	For nI := 1 To Len(aCampos)
		nTotal += TamSX3(aCampos[nI])[1]
	Next nI

	// A coluna CT2_KEY tem 200 posicoes, e a query devolve o campo
	// completado com espacos ate esse tamanho: tira os do fim
	cChave := RTrim(cChave)

	If Len(cChave) > nTotal
		cErro := "CT2_KEY maior que o esperado (" + cValToChar(Len(cChave)) + ;
		         " posicoes, esperado " + cValToChar(nTotal) + "): " + cChave
		Return {}
	EndIf

	// O RTRIM do SQL pode ter cortado os brancos do fim: completa
	cChave := PadR(cChave, nTotal)

	For nI := 1 To Len(aCampos)
		nTam := TamSX3(aCampos[nI])[1]
		aAdd(aRet, SubStr(cChave, nPos, nTam))
		nPos += nTam
	Next nI

Return aRet

/*
DataAprov - converte AAAAMMDD em data; se vier vazio usa o padrao
*/
Static Function DataAprov(cData, dPadrao)
Return IIf(Empty(cData), dPadrao, StoD(cData))

/*
MoedaAprov - converte a moeda do SAP no numero da moeda do Protheus
VERIFICAR: hoje tudo vai como moeda 1 (BRL)
*/
Static Function MoedaAprov(cMoeda)

	Local nMoeda := 1

	If !Empty(cMoeda) .And. Upper(cMoeda) <> "BRL"
		ConOut("[GLHSAP04] Moeda " + cMoeda + " ainda nao tratada. Gravando como moeda 1.")
	EndIf

Return nMoeda

/*
MarcaAprov - grava o STATUS da linha lida (S = gravou / E = erro)
*/
Static Function MarcaAprov(cIfNum, cIfItm, cStatus)

	Local cTabela := AllTrim(SuperGetMV("MV_XAPRTAB", .F., TAB_APR))
	Local cSql    := ""

	cSql := "UPDATE " + cTabela + " " + ;
	        "SET [STATUS] = '" + cStatus + "', " + ;
	        "    LASTDATE = '" + DtoS(Date()) + "', " + ;
	        "    LASTTIME = '" + StrTran(Time(), ":", "") + "' " + ;
	        "WHERE IFNUM = '" + cIfNum + "' AND IFITM = '" + cIfItm + "' "

	If TcSqlExec(cSql) < 0
		ConOut("[GLHSAP04] ERRO ao gravar STATUS: " + TcSqlError())
	EndIf

Return

/*
GrvTitRec - grava UM titulo a receber (SE1) pela FINA040
aDados : array { {"CAMPO", valor}, ... }
cErro  : (por referencia) mensagem de erro, quando falhar
Retorno: .T. gravou / .F. nao gravou
*/
Static Function GrvTitRec(aDados, cErro)

	Local aArea    := GetArea()
	Local cFilSE1  := xFilial("SE1")
	Local cPrefixo := PadR(PegaVal(aDados, "E1_PREFIXO", ""), TamSX3("E1_PREFIXO")[1])
	Local cNumero  := PadR(PegaVal(aDados, "E1_NUM"    , ""), TamSX3("E1_NUM")[1])
	Local cParcela := PadR(PegaVal(aDados, "E1_PARCELA", ""), TamSX3("E1_PARCELA")[1])
	Local cTipo    := PadR(PegaVal(aDados, "E1_TIPO"   , ""), TamSX3("E1_TIPO")[1])
	Local cCliente := PadR(PegaVal(aDados, "E1_CLIENTE", ""), TamSX3("E1_CLIENTE")[1])
	Local cLoja    := PadR(PegaVal(aDados, "E1_LOJA"   , ""), TamSX3("E1_LOJA")[1])
	Local cNaturez := PadR(PegaVal(aDados, "E1_NATUREZ", ""), TamSX3("E1_NATUREZ")[1])
	Local lRet     := .F.
	Local aAuto    := {}

	Private lMsErroAuto    := .F.
	Private lMsHelpAuto    := .T.
	Private lAutoErrNoFile := .T.

	// 1) Confere o que precisa existir antes de chamar a rotina padrao
	SA1->(DbSetOrder(1))   // A1_FILIAL + A1_COD + A1_LOJA
	If !SA1->(DbSeek(xFilial("SA1") + cCliente + cLoja))
		cErro := "Cliente " + AllTrim(cCliente) + "/" + AllTrim(cLoja) + " nao existe na SA1."
		RestArea(aArea)
		Return .F.
	EndIf

	SED->(DbSetOrder(1))   // ED_FILIAL + ED_CODIGO
	If !SED->(DbSeek(xFilial("SED") + cNaturez))
		cErro := "Natureza " + AllTrim(cNaturez) + " nao existe na SED."
		RestArea(aArea)
		Return .F.
	EndIf

	// 2) Nao grava de novo um titulo que ja existe
	SE1->(DbSetOrder(1))   // E1_FILIAL + E1_PREFIXO + E1_NUM + E1_PARCELA + E1_TIPO
	If SE1->(DbSeek(cFilSE1 + cPrefixo + cNumero + cParcela + cTipo))
		cErro := "Titulo " + AllTrim(cPrefixo) + "/" + AllTrim(cNumero) + " ja existe na SE1."
		RestArea(aArea)
		Return .F.
	EndIf

	// 3) Monta os dados no formato do ExecAuto
	aAuto := MontaAuto(aDados, "SE1")

	// RA (recebimento antecipado) exige banco, agencia e conta
	If AllTrim(cTipo) == "RA"
		If !BancoAdt(@aAuto, "CBCOAUTO", "CAGEAUTO", "CCTAAUTO", @cErro)
			RestArea(aArea)
			Return .F.
		EndIf
	EndIf

	// 4) Grava pela rotina padrao (3 = inclusao)
	MsExecAuto({|x, y| FINA040(x, y)}, aAuto, 3)

	If lMsErroAuto
		cErro := LeErroAuto()
	Else
		lRet := .T.
	EndIf

	RestArea(aArea)

Return lRet

/*
GrvTitPag - grava UM titulo a pagar (SE2) pela FINA050
aDados : array { {"CAMPO", valor}, ... }
cErro  : (por referencia) mensagem de erro, quando falhar
Retorno: .T. gravou / .F. nao gravou
*/
Static Function GrvTitPag(aDados, cErro)

	Local aArea    := GetArea()
	Local cFilSE2  := xFilial("SE2")
	Local cPrefixo := PadR(PegaVal(aDados, "E2_PREFIXO", ""), TamSX3("E2_PREFIXO")[1])
	Local cNumero  := PadR(PegaVal(aDados, "E2_NUM"    , ""), TamSX3("E2_NUM")[1])
	Local cParcela := PadR(PegaVal(aDados, "E2_PARCELA", ""), TamSX3("E2_PARCELA")[1])
	Local cTipo    := PadR(PegaVal(aDados, "E2_TIPO"   , ""), TamSX3("E2_TIPO")[1])
	Local cFornece := PadR(PegaVal(aDados, "E2_FORNECE", ""), TamSX3("E2_FORNECE")[1])
	Local cLoja    := PadR(PegaVal(aDados, "E2_LOJA"   , ""), TamSX3("E2_LOJA")[1])
	Local cNaturez := PadR(PegaVal(aDados, "E2_NATUREZ", ""), TamSX3("E2_NATUREZ")[1])
	Local lRet     := .F.
	Local aAuto    := {}

	Private lMsErroAuto    := .F.
	Private lMsHelpAuto    := .T.
	Private lAutoErrNoFile := .T.

	// 1) Confere o que precisa existir antes de chamar a rotina padrao
	SA2->(DbSetOrder(1))   // A2_FILIAL + A2_COD + A2_LOJA
	If !SA2->(DbSeek(xFilial("SA2") + cFornece + cLoja))
		cErro := "Fornecedor " + AllTrim(cFornece) + "/" + AllTrim(cLoja) + " nao existe na SA2."
		RestArea(aArea)
		Return .F.
	EndIf

	SED->(DbSetOrder(1))   // ED_FILIAL + ED_CODIGO
	If !SED->(DbSeek(xFilial("SED") + cNaturez))
		cErro := "Natureza " + AllTrim(cNaturez) + " nao existe na SED."
		RestArea(aArea)
		Return .F.
	EndIf

	// 2) Nao grava de novo um titulo que ja existe
	SE2->(DbSetOrder(1))   // E2_FILIAL + E2_PREFIXO + E2_NUM + E2_PARCELA + E2_TIPO + E2_FORNECE + E2_LOJA
	If SE2->(DbSeek(cFilSE2 + cPrefixo + cNumero + cParcela + cTipo + cFornece + cLoja))
		cErro := "Titulo " + AllTrim(cPrefixo) + "/" + AllTrim(cNumero) + " ja existe na SE2."
		RestArea(aArea)
		Return .F.
	EndIf

	// 3) Monta os dados no formato do ExecAuto
	aAuto := MontaAuto(aDados, "SE2")

	// PA (pagamento antecipado) exige banco, agencia e conta
	If AllTrim(cTipo) == "PA"
		If !BancoAdt(@aAuto, "AUTBANCO", "AUTAGENCIA", "AUTCONTA", @cErro)
			RestArea(aArea)
			Return .F.
		EndIf
	EndIf

	// 4) Grava pela rotina padrao (3 = inclusao)
	MsExecAuto({|x, y, z| FINA050(x, y, z)}, aAuto, , 3)

	If lMsErroAuto
		cErro := LeErroAuto()
	Else
		lRet := .T.
	EndIf

	RestArea(aArea)

Return lRet

/*
BancoAdt - inclui banco, agencia e conta no ExecAuto dos titulos
de adiantamento (RA no receber / PA no pagar).
Os dados vem dos parametros MV_XAPRBCO, MV_XAPRAGE e MV_XAPRCTA
e o banco precisa existir na SA6.
*/
Static Function BancoAdt(aAuto, cCpoBco, cCpoAge, cCpoCta, cErro)

	Local cBanco   := PadR(AllTrim(SuperGetMV("MV_XAPRBCO", .F., "")), TamSX3("A6_COD")[1])
	Local cAgencia := PadR(AllTrim(SuperGetMV("MV_XAPRAGE", .F., "")), TamSX3("A6_AGENCIA")[1])
	Local cConta   := PadR(AllTrim(SuperGetMV("MV_XAPRCTA", .F., "")), TamSX3("A6_NUMCON")[1])

	If Empty(cBanco) .Or. Empty(cAgencia) .Or. Empty(cConta)
		cErro := "Parametros MV_XAPRBCO / MV_XAPRAGE / MV_XAPRCTA (banco do adiantamento) nao preenchidos."
		Return .F.
	EndIf

	SA6->(DbSetOrder(1))   // A6_FILIAL + A6_COD + A6_AGENCIA + A6_NUMCON
	If !SA6->(DbSeek(xFilial("SA6") + cBanco + cAgencia + cConta))
		cErro := "Banco " + AllTrim(cBanco) + "/" + AllTrim(cAgencia) + "/" + AllTrim(cConta) + " nao existe na SA6."
		Return .F.
	EndIf

	aAdd(aAuto, {cCpoBco, cBanco  , Nil})
	aAdd(aAuto, {cCpoAge, cAgencia, Nil})
	aAdd(aAuto, {cCpoCta, cConta  , Nil})

Return .T.

/*
MontaAuto - transforma { {"CAMPO", valor} } no formato do ExecAuto
{ {"CAMPO", valor, Nil} } e coloca na ordem do dicionario (SX3)
*/
Static Function MontaAuto(aDados, cAlias)

	Local aAuto := {}
	Local nI    := 0

	For nI := 1 To Len(aDados)
		aAdd(aAuto, {aDados[nI][1], aDados[nI][2], Nil})
	Next nI

Return FWVetByDic(aAuto, cAlias)

/*
PegaVal - devolve o valor de um campo do array de dados
*/
Static Function PegaVal(aDados, cCampo, xPadrao)

	Local nPos := aScan(aDados, {|x| AllTrim(Upper(x[1])) == cCampo})

Return IIf(nPos > 0, aDados[nPos][2], xPadrao)

/*
LeErroAuto - junta em texto o erro que o ExecAuto devolveu
*/
Static Function LeErroAuto()

	Local aLog  := GetAutoGRLog()
	Local cTxt  := ""
	Local nI    := 0

	For nI := 1 To Len(aLog)
		cTxt += AllTrim(aLog[nI]) + " "
	Next nI

Return AllTrim(cTxt)

/*
SchedDef - permite cadastrar o job U_GLHSAP04 no Schedule (SIGACFG)
*/
Static Function SchedDef()

	Local aParam := {}

	// Tipo "P" = Processo, sem pergunte (SX1), sem alias, sem ordem
	aParam := {"P", "PARAMDEF", "", {}, ""}

Return aParam
