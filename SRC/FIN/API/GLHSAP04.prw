#Include 'Protheus.ch'
#include "tbiconn.ch"

/***********************************************************************
Autor: Otavio Barreiro
Data: 05/12/2026
Rotina: Financeiro
Função: GLHSAP04
Info: Baixa automática dos títulos a receber (SE1) e a pagar (SE2)
      compensados no SAP, conforme TOTVS_IF_RC_CLEAR_DOC, gerando log
      Acha o título de dois jeitos:
       - pela CT2_KEY (da CLEAR_DOC, do Key Map ou da ZZJ);
       - linha sem CT2_KEY (documento do SAP): pelo BELNR (10 últimos
         caracteres do SAP_KEY_CLRED) -> prefixo MV_XAPRPRF (padrão SAP)
         + 9 últimos dígitos do BELNR, igual ao GLHSAP03.
      CLEARED = 'N' (compensação cancelada no SAP) ainda não é tratado:
      a linha é pulada e aparece no resumo.
************************************************************************/
User Function GLHSAP04(aParam)

    Local aBaixa   := {}
    Local cTemp    := ""
    Local cQuery   := ""
    Local aArea    := {}
    Local cType    := ""
    Local cQryKey  := ""
    Local cAliasKey:= GetNextAlias()
    Local cChave   := ""
    Local cChaveLog:= ""
    Local cPrefSap := ""
    Local cNumSap  := ""
    Local cBelnr   := ""
    Local cLog     := ""
    Local cErro    := ""
    Local aErro    := {}
    Local nI       := 0
    Local lAchou   := .F.
    Local lOk      := .F.
    Local cFilBkp  := ""
    Local cEmpresa   := "01"     // Empresa (usado se nao vier do Schedule)
    Local cFilialEmp := "01"     // Filial  (usado se nao vier do Schedule)
    Local lAbriuAmb  := .F.
    Local aPergAnt   := {}
    Local aPergs     := {}
    Local aRet       := {}
    Local cFilSap    := ""   //Filtro: parte da chave do SAP (SAP_KEY_CLRED)
    Local cFilChave  := ""   //Filtro: parte da chave do título (CT2_KEY)
    Local cFilTipo   := ""   //Filtro: REC ou PAY
    Local dFilDe     := CtoD("")   //Filtro: data da compensação (AEDAT) de
    Local dFilAte    := CtoD("")   //Filtro: data da compensação (AEDAT) até
    Local cDtSql     := ""

    //Conta usada na baixa (preenchidas depois de abrir o ambiente)
    Local cBcoRec  := ""
    Local cAgeRec  := ""
    Local cCtaRec  := ""
    Local cBcoPag  := ""
    Local cAgePag  := ""
    Local cCtaPag  := ""
    Local cHistBx  := ""

    Private lMsErroAuto    := .F.
    Private lMsHelpAuto    := .T.   //Erro do ExecAuto vai para o log, sem abrir Help na tela
    Private lAutoErrNoFile := .T.

    //Quando roda pelo Schedule, empresa e filial chegam no aParam
    If ValType(aParam) == "A" .And. Len(aParam) >= 2
        cEmpresa   := aParam[1]
        cFilialEmp := aParam[2]
    EndIf

    //Só abre o ambiente se ainda não estiver aberto (rodando direto pelo SmartClient ou job)
    If Select("SX2") == 0
        RpcSetType(3)
        RpcSetEnv(cEmpresa, cFilialEmp)
        lAbriuAmb := .T.
    EndIf

    //Pelo menu: tela de filtros (em branco = todos). Pelo Schedule (sem tela): processa tudo
    If !IsBlind()
        aAdd(aPergs, {1, "Chave SAP contem"       , Space(30), "@!", "", "", "", 120, .F.})
        aAdd(aPergs, {1, "Chave do titulo contem" , Space(60), ""  , "", "", "", 160, .F.})
        aAdd(aPergs, {1, "Tipo (REC ou PAY)"      , Space(3) , "@!", "", "", "", 30 , .F.})
        aAdd(aPergs, {1, "Data compensacao de"    , CtoD("") , ""  , "", "", "", 50 , .F.})
        aAdd(aPergs, {1, "Data compensacao ate"   , CtoD("") , ""  , "", "", "", 50 , .F.})

        If !ParamBox(aPergs, "Baixa dos títulos compensados no SAP - filtros (em branco = todos)", @aRet)
            If lAbriuAmb
                RpcClearEnv()
            EndIf
            Return
        EndIf

        cFilSap   := AllTrim(aRet[1])
        cFilChave := AllTrim(aRet[2])
        cFilTipo  := Upper(AllTrim(aRet[3]))
        dFilDe    := aRet[4]
        dFilAte   := aRet[5]

        If !Empty(dFilDe) .And. !Empty(dFilAte) .And. dFilAte < dFilDe
            MsgStop("A 'Data ate' não pode ser menor que a 'Data de'.", "GLHSAP04")
            If lAbriuAmb
                RpcClearEnv()
            EndIf
            Return
        EndIf

        If !Empty(cFilTipo) .And. !(cFilTipo $ "REC|PAY")
            MsgStop("Tipo deve ser REC, PAY ou em branco (todos).", "GLHSAP04")
            If lAbriuAmb
                RpcClearEnv()
            EndIf
            Return
        EndIf
    EndIf

    aArea   := GetArea()
    cFilBkp := cFilAnt

    //Conta usada na baixa (parâmetros com CX1 como padrão, cliente pode trocar no Configurador)
    cBcoRec := SuperGetMV("MV_XSAPBCR", .F., "CX1")                    //Banco baixa a receber
    cAgeRec := SuperGetMV("MV_XSAPAGR", .F., "00001")                  //Agência baixa a receber
    cCtaRec := SuperGetMV("MV_XSAPCTR", .F., "0000000001")             //Conta baixa a receber
    cBcoPag := SuperGetMV("MV_XSAPBCP", .F., "CX1")                    //Banco baixa a pagar
    cAgePag := SuperGetMV("MV_XSAPAGP", .F., "00001")                  //Agência baixa a pagar
    cCtaPag := SuperGetMV("MV_XSAPCTP", .F., "0000000001")             //Conta baixa a pagar
    cHistBx := SuperGetMV("MV_XSAPHIS", .F., "BAIXA COMPENSACAO SAP")  //Histórico da baixa

    cTemp := GetNextAlias()

    //Abre a ZZJ pelo Protheus antes da query: na primeira vez, isso cria a tabela física
    DbSelectArea("ZZJ")

    //Chaves compensadas no SAP com o tipo do documento enviado (REC/PAY)
    //Tabelas ficam no banco PROTHEUS_SAP_EAI, por isso o nome completo (banco.dbo.tabela)
    //COLLATE DATABASE_DEFAULT: a ZZJ fica no banco do Protheus, que pode ter outra collation
    //
    //Chave do título (CT2_KEY), nesta ordem:
    // 1) CT2_KEY da própria CLEAR_DOC
    // 2) CT2_KEY do Key Map (TOTVS_IF_RC_DOC_MAPPING), pela chave do SAP (SAP_KEY_CLRED = SAP_KEY)
    // 3) CT2_KEY da ZZJ (o que nós enviamos), pela chave do TOTVS (IFNUM):
    //    TOTVS_KEY_CLRED da CLEAR_DOC ou TOTVS_KEY do Key Map
    // 4) Se nada achar: fica vazia e o título é procurado por prefixo SAP + BELNR (mais abaixo)
    cQryKey := "SELECT DISTINCT "
    cQryKey += "  CT2_KEY  = K.CHAVE, "
    cQryKey += "  SAPCLRED = ISNULL(RTRIM(RC.SAP_KEY_CLRED), ''), "
    cQryKey += "  CLEARED  = ISNULL(RTRIM(RC.CLEARED), ''), "
    //Tipo (REC/PAY): primeiro da For approval (mais seguro); se não tiver, da ZZJ (o que nós enviamos)
    cQryKey += "  TIPO = COALESCE(NULLIF(RTRIM(SD.TYPE), ''), NULLIF(RTRIM(ZJ.ZZJ_TYPE), ''), NULLIF(RTRIM(ZT.ZZJ_TYPE), ''), '') "
    cQryKey += "FROM PROTHEUS_SAP_EAI.dbo.TOTVS_IF_RC_CLEAR_DOC RC "
    //Key Map pela chave do SAP
    cQryKey += "LEFT JOIN PROTHEUS_SAP_EAI.dbo.TOTVS_IF_RC_DOC_MAPPING DM "
    cQryKey += "       ON DM.SAP_KEY = RC.SAP_KEY_CLRED AND ISNULL(RC.SAP_KEY_CLRED, '') <> '' "
    //ZZJ pela chave do TOTVS (IFNUM)
    cQryKey += "OUTER APPLY (SELECT TOP 1 Z.ZZJ_CT2KEY, Z.ZZJ_TYPE FROM " + RetSqlName("ZZJ") + " Z "
    cQryKey += "             WHERE Z.ZZJ_IFNUM = COALESCE(NULLIF(RTRIM(RC.TOTVS_KEY_CLRED), ''), NULLIF(RTRIM(DM.TOTVS_KEY), '')) COLLATE DATABASE_DEFAULT "
    cQryKey += "               AND Z.D_E_L_E_T_ = ' ') ZT "
    //Chave final (sem LTRIM: começa pela filial, que pode ser em branco)
    cQryKey += "CROSS APPLY (SELECT CHAVE = COALESCE( "
    cQryKey += "                 NULLIF(RTRIM(RC.CT2_KEY), '') COLLATE DATABASE_DEFAULT, "
    cQryKey += "                 NULLIF(RTRIM(DM.CT2_KEY), '') COLLATE DATABASE_DEFAULT, "
    cQryKey += "                 NULLIF(RTRIM(ZT.ZZJ_CT2KEY), '') COLLATE DATABASE_DEFAULT, '')) K "
    cQryKey += "LEFT JOIN PROTHEUS_SAP_EAI.dbo.TOTVS_IF_RC_DOC_FOR_APPROVAL SD "
    cQryKey += "       ON SD.CT2_KEY COLLATE DATABASE_DEFAULT = K.CHAVE AND K.CHAVE <> '' "
    cQryKey += "LEFT JOIN " + RetSqlName("ZZJ") + " ZJ ON ZJ.ZZJ_CT2KEY = K.CHAVE "
    cQryKey += "      AND ZJ.D_E_L_E_T_ = ' ' AND K.CHAVE <> '' "
    //Linha com chave do título ou com a chave do SAP (documento do SAP)
    cQryKey += "WHERE ( K.CHAVE <> '' OR ISNULL(RC.SAP_KEY_CLRED, '') <> '' ) "
    //Filtros da tela (em branco = todos)
    If !Empty(cFilSap)
        cQryKey += "  AND RC.SAP_KEY_CLRED LIKE '%" + StrTran(cFilSap, "'", "''") + "%' "
    EndIf
    If !Empty(cFilChave)
        cQryKey += "  AND K.CHAVE LIKE '%" + StrTran(cFilChave, "'", "''") + "%' "
    EndIf
    //Data da compensação (AEDAT, char): aceita AAAAMMDD e DD.MM.AAAA
    If !Empty(dFilDe) .Or. !Empty(dFilAte)
        cDtSql := "(CASE WHEN LTRIM(RTRIM(RC.AEDAT)) LIKE '__.__.____' " + ;
                  "THEN RIGHT(LTRIM(RTRIM(RC.AEDAT)), 4) + SUBSTRING(LTRIM(RTRIM(RC.AEDAT)), 4, 2) + LEFT(LTRIM(RTRIM(RC.AEDAT)), 2) " + ;
                  "ELSE REPLACE(LTRIM(RTRIM(RC.AEDAT)), '-', '') END)"
        If !Empty(dFilDe)
            cQryKey += "  AND " + cDtSql + " >= '" + DtoS(dFilDe) + "' "
        EndIf
        If !Empty(dFilAte)
            cQryKey += "  AND " + cDtSql + " <= '" + DtoS(dFilAte) + "' "
        EndIf
    EndIf

    //Sem ChangeQuery: ele passa tudo para maiúsculo (DBO) e o banco não acha a tabela.
    //A query já está em SQL Server, igual aos fontes GLHSAP03, GLHSAP05 e GLHSAP06

    DbUseArea(.T.,"TOPCONN",TcGenQry(,,cQryKey),cAliasKey,.F.,.T.)

    While !(cAliasKey)->(Eof())

        //Só RTrim: a chave começa pela filial, que pode vir em branco (igual ao GLHSAP03)
        cChave := RTrim((cAliasKey)->CT2_KEY)
        cType  := Upper(AllTrim((cAliasKey)->TIPO))
        cBelnr := ""

        //Documento do SAP (sem CT2_KEY): título = prefixo SAP + 9 últimos dígitos do BELNR
        If Empty(cChave)
            cBelnr   := Right(AllTrim((cAliasKey)->SAPCLRED), 10)
            cPrefSap := PadR(AllTrim(SuperGetMV("MV_XAPRPRF", .F., "SAP")), TamSX3("E1_PREFIXO")[1])
            cNumSap  := PadR(Right(cBelnr, TamSX3("E1_NUM")[1]), TamSX3("E1_NUM")[1])

            //Sem tipo: descobre se o título está na SE1 ou na SE2
            If Empty(cType)
                SE1->(DbSetOrder(1))   //E1_FILIAL+E1_PREFIXO+E1_NUM+E1_PARCELA+E1_TIPO
                SE2->(DbSetOrder(1))   //E2_FILIAL+E2_PREFIXO+E2_NUM+E2_PARCELA+E2_TIPO+E2_FORNECE+E2_LOJA
                If SE1->(DbSeek(xFilial("SE1") + cPrefSap + cNumSap))
                    cType := "REC"
                ElseIf SE2->(DbSeek(xFilial("SE2") + cPrefSap + cNumSap))
                    cType := "PAY"
                EndIf
            EndIf
        EndIf

        //Filtro de tipo da tela (REC/PAY): o tipo só é conhecido aqui
        If !Empty(cFilTipo) .And. cType <> cFilTipo
            (cAliasKey)->(DbSkip())
            Loop
        EndIf

        //Chave que aparece no log: CT2_KEY ou a chave do SAP
        cChaveLog := IIf(Empty(cChave), AllTrim((cAliasKey)->SAPCLRED), cChave)

        //Compensação cancelada no SAP: ainda não tratada, só avisa
        If Upper(AllTrim((cAliasKey)->CLEARED)) == "N"
            cLog += "CANCELAMENTO NAO TRATADO (CLEARED = N) - Registro: " + cChaveLog + CRLF
            (cAliasKey)->(DbSkip())
            Loop
        EndIf

        //REC = título a receber (SE1) / PAY = título a pagar (SE2)
        If cType == "REC"

            //Títulos a receber da chave que ainda possuem saldo
            cQuery := "SELECT * FROM "+RetSqlName("SE1") + " "
            If Empty(cChave)
                cQuery += "WHERE E1_FILIAL = '" + xFilial("SE1") + "' AND E1_PREFIXO = '" + cPrefSap + "' AND E1_NUM = '" + cNumSap + "' "
            Else
                cQuery += "WHERE E1_FILIAL+E1_CLIENTE+E1_LOJA+E1_PREFIXO+E1_NUM+E1_PARCELA+E1_TIPO = '" + cChave + "' "
            EndIf
            cQuery += "AND E1_SALDO > 0 "
            cQuery += "AND D_E_L_E_T_ <> '*' "

             //Proteção para verificar se há dados já na tabela temporária
            If Select(cTemp) > 0
                (cTemp)->(DbCloseArea())
                cTemp := GetNextAlias()
            Endif
                
            //Conversão da query para a sintaxe do banco de dados do cliente
            cQuery := ChangeQuery(cQuery)
            
            //Execução da query no banco de dados 
            DbUseArea(.T.,"TOPCONN",TcGenQry(,,cQuery),cTemp,.F.,.T.)
            
            DbSelectArea(cTemp)

            lAchou := .F.

            While !(cTemp)->(Eof())

                lAchou := .T.

                aBaixa := {}

                AAdd(aBaixa, {"E1_PREFIXO"  , (cTemp)->E1_PREFIXO, Nil})
                AAdd(aBaixa, {"E1_NUM"      , (cTemp)->E1_NUM    , Nil})
                AAdd(aBaixa, {"E1_PARCELA"  , (cTemp)->E1_PARCELA, Nil})
                AAdd(aBaixa, {"E1_TIPO"     , (cTemp)->E1_TIPO   , Nil})
                AAdd(aBaixa, {"E1_CLIENTE"  , (cTemp)->E1_CLIENTE, Nil})
                AAdd(aBaixa, {"E1_LOJA"     , (cTemp)->E1_LOJA   , Nil})
                //Baixa pelo saldo total, motivo NOR na conta dos parâmetros MV_XSAPBCR/AGR/CTR
                AAdd(aBaixa, {"AUTMOTBX"    , "NOR"              , Nil})
                AAdd(aBaixa, {"AUTBANCO"    , cBcoRec            , Nil})
                AAdd(aBaixa, {"AUTAGENCIA"  , cAgeRec            , Nil})
                AAdd(aBaixa, {"AUTCONTA"    , cCtaRec            , Nil})
                AAdd(aBaixa, {"AUTDTBAIXA"  , dDataBase          , Nil})
                AAdd(aBaixa, {"AUTDTCREDITO", dDataBase          , Nil})
                AAdd(aBaixa, {"AUTHIST"     , cHistBx            , Nil})
                AAdd(aBaixa, {"AUTJUROS"    , 0                  , Nil})
                AAdd(aBaixa, {"AUTVALREC"   , (cTemp)->E1_SALDO  , Nil})

                lMsErroAuto := .F.

                //Posiciona na filial do título antes da baixa
                If !Empty((cTemp)->E1_FILIAL)
                    cFilAnt := (cTemp)->E1_FILIAL
                EndIf

                //Não contabiliza a baixa (a contabilidade da compensação fica no SAP)
                //FIN070: MV_PAR01 = Mostra Lanc Contab / MV_PAR04 = Contabiliza On Line (2 = Não)
                aPergAnt := AjustaPerg("FIN070", {{"MV_PAR01", 2}, {"MV_PAR04", 2}})

                MSExecAuto({|x,y| Fina070(x,y)}, aBaixa, 3) //Operação a ser realizada (3 = Baixa, 5 = cancelamento, 6 = Exclusão)

                //Volta as perguntas do usuário como estavam
                AjustaPerg("FIN070", aPergAnt)

                //Volta para a filial original
                cFilAnt := cFilBkp

                lOk   := !lMsErroAuto
                cErro := ""

                If lMsErroAuto
                    aErro := GetAutoGRLog()
                    For nI := 1 To Len(aErro)
                        cErro += aErro[nI] + CRLF
                    Next nI
                    cLog += "ERRO - " + cType + " - Registro: " + cChaveLog + CRLF + cErro + CRLF
                Else
                    cLog += "OK   - " + cType + " - Baixa realizada com sucesso para o registro: " + cChaveLog + CRLF
                EndIf

                //Log na ZZL (04 = Baixa Receber)
                U_GLH07LOG("04", IIf(lOk, "1", "2"), IIf(lOk, "Baixa realizada com sucesso", cErro), ;
                           "SE1", (cTemp)->E1_FILIAL, cChaveLog, (cTemp)->R_E_C_N_O_, ;
                           aBaixa, IIf(lOk, "Baixa realizada com sucesso", cErro), "GLHSAP04", .T.)

                (cTemp)->(DbSkip())
            EndDo

            If !lAchou
                cLog += "NAO ENCONTRADO - " + cType + " - Registro: " + cChaveLog + " (chave nao bate | titulo sem saldo | Já Baixado)" + CRLF

                //Log na ZZL (04 = Baixa Receber)
                U_GLH07LOG("04", "2", "Titulo nao encontrado (chave nao bate, sem saldo ou ja baixado)", ;
                           "SE1", "", cChaveLog, 0, "", "", "GLHSAP04")
            EndIf

            (cTemp)->(DbCloseArea())

        ElseIf cType == "PAY"

            //Títulos a pagar da chave que ainda possuem saldo
            cQuery := "SELECT * FROM " + RetSqlName("SE2") + " "
            If Empty(cChave)
                cQuery += "WHERE E2_FILIAL = '" + xFilial("SE2") + "' AND E2_PREFIXO = '" + cPrefSap + "' AND E2_NUM = '" + cNumSap + "' "
            Else
                cQuery += "WHERE E2_FILIAL+E2_PREFIXO+E2_NUM+E2_PARCELA+E2_TIPO+E2_FORNECE+E2_LOJA = '" + cChave + "' "
            EndIf
            cQuery += "AND E2_SALDO > 0 "
            cQuery += "AND D_E_L_E_T_ <> '*' "

             //Proteção para verificar se há dados já na tabela temporária
            If Select(cTemp) > 0
                (cTemp)->(DbCloseArea())
                cTemp := GetNextAlias()
            Endif
                
            //Conversão da query para a sintaxe do banco de dados do cliente
            cQuery := ChangeQuery(cQuery)
            
            //Execução da query no banco de dados 
            DbUseArea(.T.,"TOPCONN",TcGenQry(,,cQuery),cTemp,.F.,.T.)
            
            DbSelectArea(cTemp)

            lAchou := .F.

            While !(cTemp)->(Eof())

                lAchou := .T.

                aBaixa := {}

                AAdd(aBaixa, {"E2_PREFIXO"  , (cTemp)->E2_PREFIXO, Nil})
                AAdd(aBaixa, {"E2_NUM"      , (cTemp)->E2_NUM    , Nil})
                AAdd(aBaixa, {"E2_PARCELA"  , (cTemp)->E2_PARCELA, Nil})
                AAdd(aBaixa, {"E2_TIPO"     , (cTemp)->E2_TIPO   , Nil})
                AAdd(aBaixa, {"E2_FORNECE"  , (cTemp)->E2_FORNECE, Nil})
                AAdd(aBaixa, {"E2_LOJA"     , (cTemp)->E2_LOJA   , Nil})
                //Baixa pelo saldo total, motivo DEB na conta dos parâmetros MV_XSAPBCP/AGP/CTP
                AAdd(aBaixa, {"AUTMOTBX"    , "DEB"              , Nil})
                AAdd(aBaixa, {"AUTBANCO"    , cBcoPag            , Nil})
                AAdd(aBaixa, {"AUTAGENCIA"  , cAgePag            , Nil})
                AAdd(aBaixa, {"AUTCONTA"    , cCtaPag            , Nil})
                AAdd(aBaixa, {"AUTDTBAIXA"  , dDataBase          , Nil})
                AAdd(aBaixa, {"AUTDTDEB"    , dDataBase          , Nil})
                AAdd(aBaixa, {"AUTHIST"     , cHistBx            , Nil})
                AAdd(aBaixa, {"AUTJUROS"    , 0                  , Nil})
                AAdd(aBaixa, {"AUTVLRPG"    , (cTemp)->E2_SALDO  , Nil})

                lMsErroAuto := .F.

                //Posiciona na filial do título antes da baixa
                If !Empty((cTemp)->E2_FILIAL)
                    cFilAnt := (cTemp)->E2_FILIAL
                EndIf

                //Não contabiliza a baixa (a contabilidade da compensação fica no SAP)
                //No FINA080 isso vai na própria chamada (TDN): 5º parâmetro = mostra lançamento,
                //6º parâmetro = contabiliza on-line. Os dois .F.

                MSExecAuto({|a,b,c,d,e,f| Fina080(a,b,c,d,e,f)}, aBaixa, 3, , , .F., .F.) //Operação a ser realizada (3 = Baixa, 5 = cancelamento, 6 = Exclusão)

                //Volta para a filial original
                cFilAnt := cFilBkp

                lOk   := !lMsErroAuto
                cErro := ""

                If lMsErroAuto
                    aErro := GetAutoGRLog()
                    For nI := 1 To Len(aErro)
                        cErro += aErro[nI] + CRLF
                    Next nI
                    cLog += "ERRO - " + cType + " - Registro: " + cChaveLog + CRLF + cErro + CRLF
                Else
                    cLog += "OK   - " + cType + " - Baixa realizada com sucesso para o registro: " + cChaveLog + CRLF
                EndIf

                //Log na ZZL (05 = Baixa Pagar)
                U_GLH07LOG("05", IIf(lOk, "1", "2"), IIf(lOk, "Baixa realizada com sucesso", cErro), ;
                           "SE2", (cTemp)->E2_FILIAL, cChaveLog, (cTemp)->R_E_C_N_O_, ;
                           aBaixa, IIf(lOk, "Baixa realizada com sucesso", cErro), "GLHSAP04", .T.)

                (cTemp)->(DbSkip())
            EndDo

            If !lAchou
                cLog += "NAO ENCONTRADO - " + cType + " - Registro: " + cChaveLog + " (chave nao bate ou titulo sem saldo | Já Baixado)" + CRLF

                //Log na ZZL (05 = Baixa Pagar)
                U_GLH07LOG("05", "2", "Titulo nao encontrado (chave nao bate, sem saldo ou ja baixado)", ;
                           "SE2", "", cChaveLog, 0, "", "", "GLHSAP04")
            EndIf

            (cTemp)->(DbCloseArea())

        Else

            cLog += "TIPO INVALIDO OU TITULO NAO ENCONTRADO - [" + cType + "] - Registro: " + cChaveLog + CRLF

        Endif

        (cAliasKey)->(DbSkip())
    EndDo

    (cAliasKey)->(DbCloseArea())

    RestArea(aArea)

    If Empty(cLog)
        cLog := "Nenhum registro encontrado para processar." + CRLF
    EndIf

    //Log fica gravado na ZZL; aqui só exibe o resumo em tela quando houver interface
    If !IsBlind()
        SHOWLOG(cLog)
    EndIf

    //Fecha o ambiente se foi aberto aqui
    If lAbriuAmb
        RpcClearEnv()
    EndIf

Return

/*
AjustaPerg - muda os MV_PAR de uma pergunta (SX1) e devolve os
valores anteriores, para restaurar depois chamando de novo com eles.
Grava no profile do usuário (SetMVValue), porque a rotina padrão
(FINA070/FINA080) lê a pergunta de novo e ignoraria só a variável.
aPars: { {"MV_PAR04", 2}, ... }
*/
Static Function AjustaPerg(cPerg, aPars)

    Local aAnt := {}
    Local nI   := 0

    //Carrega os valores atuais da pergunta
    Pergunte(cPerg, .F.)

    For nI := 1 To Len(aPars)
        aAdd(aAnt, {aPars[nI][1], &(aPars[nI][1])})
        SetMVValue(cPerg, aPars[nI][1], aPars[nI][2])
    Next nI

Return aAnt
