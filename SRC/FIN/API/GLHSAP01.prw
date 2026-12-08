#Include 'Protheus.ch'
#Include 'Topconn.ch'
#Include 'TbiConn.ch'

/***********************************************************************
Autor: Nicolas B Fernandes
Data: 03/12/2026
Uso: Glovis
Tipo: Job
Rotina: Financeiro
Função: GLHSAP01
Info: Envia os lançamentos contábeis (CT2) de Contas a Pagar (SE2) e
      Contas a Receber (SE1) para a tabela TOTVS_IF_RC_DOC_FOR_APPROVAL
      (banco PROTHEUS_SAP_EAI).
************************************************************************/

/*
+-------------------        GLHSAP01      -------------------------+
| Job: envia lancamentos contabeis (CT2) de Contas a Pagar (SE2)    |
| e Contas a Receber (SE1) do banco PROTHEUS_SAP para a tabela      |
| TOTVS_IF_RC_DOC_FOR_APPROVAL do banco PROTHEUS_SAP_EAI.           |
|                                                                    |
| Como funciona:                                                     |
|  - Monta UM comando INSERT ... SELECT e executa no SQL Server.    |
|  - O NOT EXISTS impede gravar o mesmo registro duas vezes.        |
|  - Le apenas os ultimos N dias da CT2 (nDiasAtras).               |
|                                                                    |
| Requisito: os bancos PROTHEUS_SAP e PROTHEUS_SAP_EAI precisam     |
| estar na MESMA instancia do SQL Server e o usuario do DBAccess    |
| precisa ter permissao de INSERT/SELECT no PROTHEUS_SAP_EAI.       |
+--------------------------------------------------------------------+
*/

User Function GLHSAP01(aParam)

	// ---- Parametros - AJUSTAR conforme a base ----
	Local cEmpresa   := "01"     // Empresa (usado se nao vier do Schedule)
	Local cFilialEmp := "01"     // Filial  (usado se nao vier do Schedule)
	Local nDiasAtras := 30       // Quantos dias para tras ler da CT2
	Local cTabDest   := "PROTHEUS_SAP_EAI.dbo.TOTVS_IF_RC_DOC_FOR_APPROVAL"
	Local cLPPagar   := "'510','511','512','513','514','515','530','531','532'"
	Local cLPReceber := "'500','501','502','503','504','505','520','521','527'"
	// -------------------------------------------------
	Local cSql       := ""
	Local cDataIni   := ""
	Local nRet       := 0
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

	// Impede que duas execucoes do job rodem ao mesmo tempo
	If !LockByName("GLHSAP01", .F., .F.)
		ConOut("[GLHSAP01] Ja existe uma execucao em andamento. Saindo.")
		If lAbriuAmb
			RpcClearEnv()
		EndIf
		Return
	EndIf

	cDataIni := DtoS(Date() - nDiasAtras)

	ConOut("[GLHSAP01] Inicio: " + DtoC(Date()) + " " + Time() + " - CT2 a partir de " + cDataIni)

	cSql := "INSERT INTO " + cTabDest + " " + CRLF
	cSql += "  (ITEM, FILIAL, PREFIXO, NUM, PARCELA, TIPO, EMISSAO, VENCREA, VALOR, BASEIRF, " + CRLF
	cSql += "   HIST, MOEDA, MESBASE, ANOBASE, DEBITO, CCD, CREDIT, CCC, CCUSTO, XSAPCODE) " + CRLF
	cSql += "SELECT X.* FROM ( " + CRLF
	cSql += "  SELECT " + CRLF
	cSql += "    CT2.CT2_LINHA AS ITEM, " + CRLF
	cSql += "    CASE WHEN SE2.E2_NUM IS NOT NULL THEN SE2.E2_FILIAL  ELSE SE1.E1_FILIAL  END AS FILIAL, " + CRLF
	cSql += "    CASE WHEN SE2.E2_NUM IS NOT NULL THEN SE2.E2_PREFIXO ELSE SE1.E1_PREFIXO END AS PREFIXO, " + CRLF
	cSql += "    CASE WHEN SE2.E2_NUM IS NOT NULL THEN SE2.E2_NUM     ELSE SE1.E1_NUM     END AS NUM, " + CRLF
	cSql += "    CASE WHEN SE2.E2_NUM IS NOT NULL THEN SE2.E2_PARCELA ELSE SE1.E1_PARCELA END AS PARCELA, " + CRLF
	cSql += "    CASE WHEN SE2.E2_NUM IS NOT NULL THEN SE2.E2_TIPO    ELSE SE1.E1_TIPO    END AS TIPO, " + CRLF
	cSql += "    CONVERT(DATE, NULLIF(CASE WHEN SE2.E2_NUM IS NOT NULL THEN SE2.E2_EMISSAO ELSE SE1.E1_EMISSAO END, ''), 112) AS EMISSAO, " + CRLF
	cSql += "    CONVERT(DATE, NULLIF(CASE WHEN SE2.E2_NUM IS NOT NULL THEN SE2.E2_VENCREA ELSE SE1.E1_VENCREA END, ''), 112) AS VENCREA, " + CRLF
	cSql += "    CT2.CT2_VALOR AS VALOR, " + CRLF
	cSql += "    CASE WHEN SE2.E2_NUM IS NOT NULL THEN SE2.E2_BASEIRF ELSE SE1.E1_BASEIRF END AS BASEIRF, " + CRLF
	cSql += "    CT2.CT2_HIST   AS HIST, " + CRLF
	cSql += "    CT2.CT2_MOEDLC AS MOEDA, " + CRLF
	cSql += "    SUBSTRING(CT2.CT2_DATA, 5, 2) AS MESBASE, " + CRLF
	cSql += "    SUBSTRING(CT2.CT2_DATA, 1, 4) AS ANOBASE, " + CRLF
	cSql += "    CT2.CT2_DEBITO AS DEBITO, " + CRLF
	cSql += "    CT2.CT2_CCD    AS CCD, " + CRLF
	cSql += "    CT2.CT2_CREDIT AS CREDIT, " + CRLF
	cSql += "    CT2.CT2_CCC    AS CCC, " + CRLF
	cSql += "    CASE WHEN CT2.CT2_CCD <> '' THEN CT2.CT2_CCD ELSE CT2.CT2_CCC END AS CCUSTO, " + CRLF
	cSql += "    '' AS XSAPCODE " + CRLF   // TODO: definir a origem do codigo SAP
	cSql += "  FROM " + RetSqlName("CT2") + " CT2 " + CRLF

	// Contas a PAGAR: so liga quando o LP for de pagar
	cSql += "  LEFT JOIN " + RetSqlName("SE2") + " SE2 " + CRLF
	cSql += "         ON CT2.CT2_LP IN (" + cLPPagar + ") " + CRLF
	cSql += "        AND RTRIM(CT2.CT2_KEY) = RTRIM(SE2.E2_FILIAL + SE2.E2_PREFIXO + SE2.E2_NUM + SE2.E2_PARCELA " + CRLF
	cSql += "                                       + SE2.E2_TIPO + SE2.E2_FORNECE + SE2.E2_LOJA) " + CRLF
	cSql += "        AND SE2.D_E_L_E_T_ = ' ' " + CRLF

	// Contas a RECEBER: so liga quando o LP for de receber
	cSql += "  LEFT JOIN " + RetSqlName("SE1") + " SE1 " + CRLF
	cSql += "         ON CT2.CT2_LP IN (" + cLPReceber + ") " + CRLF
	cSql += "        AND RTRIM(CT2.CT2_KEY) = RTRIM(SE1.E1_FILIAL + SE1.E1_PREFIXO + SE1.E1_NUM + SE1.E1_PARCELA " + CRLF
	cSql += "                                       + SE1.E1_TIPO + SE1.E1_CLIENTE + SE1.E1_LOJA) " + CRLF
	cSql += "        AND SE1.D_E_L_E_T_ = ' ' " + CRLF

	cSql += "  WHERE CT2.D_E_L_E_T_ = ' ' " + CRLF
	cSql += "    AND CT2.CT2_DATA >= '" + cDataIni + "' " + CRLF
	cSql += "    AND CT2.CT2_LP IN (" + cLPPagar + "," + cLPReceber + ") " + CRLF
	cSql += "    AND (SE2.E2_NUM IS NOT NULL OR SE1.E1_NUM IS NOT NULL) " + CRLF
	cSql += ") X " + CRLF

	// Nao grava o que ja existe no destino
	cSql += "WHERE NOT EXISTS ( " + CRLF
	cSql += "  SELECT 1 FROM " + cTabDest + " D " + CRLF
	cSql += "  WHERE D.FILIAL  = X.FILIAL " + CRLF
	cSql += "    AND D.PREFIXO = X.PREFIXO " + CRLF
	cSql += "    AND D.NUM     = X.NUM " + CRLF
	cSql += "    AND D.PARCELA = X.PARCELA " + CRLF
	cSql += "    AND D.TIPO    = X.TIPO " + CRLF
	cSql += "    AND D.ITEM    = X.ITEM " + CRLF
	cSql += "    AND D.DEBITO  = X.DEBITO " + CRLF
	cSql += "    AND D.CREDIT  = X.CREDIT " + CRLF
	cSql += ") "

	nRet := TcSqlExec(cSql)

	If nRet < 0
		ConOut("[GLHSAP01] ERRO ao gravar: " + TcSqlError())
	Else
		ConOut("[GLHSAP01] Gravacao concluida com sucesso.")
	EndIf

	ConOut("[GLHSAP01] Fim: " + DtoC(Date()) + " " + Time())

	UnLockByName("GLHSAP01", .F., .F.)

	If lAbriuAmb
		RpcClearEnv()
	EndIf

Return

/*
SchedDef - permite cadastrar a rotina no Schedule do Protheus (SIGACFG)
*/
Static Function SchedDef()

	Local aParam := {}

	// Tipo "P" = Processo, sem pergunte (SX1), sem alias, sem ordem
	aParam := {"P", "PARAMDEF", "", {}, ""}

Return aParam
