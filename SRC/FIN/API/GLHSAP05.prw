#Include 'Protheus.ch'
#include "tbiconn.ch"

/***********************************************************************
Autor: Otavio Barreiro
Data: 05/12/2026
Rotina: Financeiro
Função: GLHSAP05
Info: Baixa automática dos títulos a receber (SE1) e a pagar (SE2)
      compensados no SAP, conforme TOTVS_IF_RC_CLEAR_DOC, gerando log
************************************************************************/
User Function GLHSAP05()

    Local aBaixa   := {}
    Local cTemp    := ""
    Local cQuery   := ""
    Local aArea    := GetArea()
    Local cType    := ""
    Local cQryKey  := ""
    Local cAliasKey:= GetNextAlias()
    Local cChave   := ""
    Local cLog     := ""
    Local cErro    := ""
    Local aErro    := {}
    Local nI       := 0
    Local lAchou   := .F.
    Local lOk      := .F.

    Private lMsErroAuto    := .F.
    Private lAutoErrNoFile := .T.

    cTemp := GetNextAlias()

    //Chaves compensadas no SAP com o tipo do documento enviado (REC/PAY)
	cQryKey := "USE PROTHEUS_SAP_EAI;"
    cQryKey += "SELECT DISTINCT RC.CT2_KEY, SD.TYPE AS TIPO "
    cQryKey += "FROM TOTVS_IF_RC_CLEAR_DOC RC "
    cQryKey += "INNER JOIN TOTVS_IF_RC_DOC_FOR_APPROVAL SD ON SD.CT2_KEY = RC.CT2_KEY "

    cQryKey := ChangeQuery(cQryKey)

    DbUseArea(.T.,"TOPCONN",TcGenQry(,,cQryKey),cAliasKey,.F.,.T.)

    While !(cAliasKey)->(Eof())

        cChave := AllTrim((cAliasKey)->CT2_KEY)
        cType  := Upper(AllTrim((cAliasKey)->TIPO))

        //REC = título a receber (SE1) / PAY = título a pagar (SE2)
        If cType == "REC"

            //Títulos a receber da chave que ainda possuem saldo
            cQuery := "SELECT * FROM "+RetSqlName("SE1") + " "
            cQuery += "WHERE E1_FILIAL+E1_CLIENTE+E1_LOJA+E1_PREFIXO+E1_NUM+E1_PARCELA+E1_TIPO = '" + cChave + "' "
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
                //Baixa pelo saldo total, motivo NOR no caixa CX1
                AAdd(aBaixa, {"AUTMOTBX"    , "NOR"              , Nil})
                AAdd(aBaixa, {"AUTBANCO"    , "CX1"              , Nil})
                AAdd(aBaixa, {"AUTAGENCIA"  , "00001"            , Nil})
                AAdd(aBaixa, {"AUTCONTA"    , "0000000001"       , Nil})
                AAdd(aBaixa, {"AUTDTBAIXA"  , dDataBase          , Nil})
                AAdd(aBaixa, {"AUTDTCREDITO", dDataBase          , Nil})
                AAdd(aBaixa, {"AUTHIST"     , "BAIXA TESTE"      , Nil})
                AAdd(aBaixa, {"AUTJUROS"    , 0                  , Nil})
                AAdd(aBaixa, {"AUTVALREC"   , (cTemp)->E1_SALDO  , Nil})

                lMsErroAuto := .F.

                MSExecAuto({|x,y| Fina070(x,y)}, aBaixa, 3) //Operação a ser realizada (3 = Baixa, 5 = cancelamento, 6 = Exclusão)

                lOk   := !lMsErroAuto
                cErro := ""

                If lMsErroAuto
                    aErro := GetAutoGRLog()
                    For nI := 1 To Len(aErro)
                        cErro += aErro[nI] + CRLF
                    Next nI
                    cLog += "ERRO - " + cType + " - Registro: " + cChave + CRLF + cErro + CRLF
                Else
                    cLog += "OK   - " + cType + " - Baixa realizada com sucesso para o registro: " + cChave + CRLF
                EndIf

                //Log na ZZL (04 = Baixa Receber)
                U_GLH08LOG("04", IIf(lOk, "1", "2"), IIf(lOk, "Baixa realizada com sucesso", cErro), ;
                           "SE1", (cTemp)->E1_FILIAL, cChave, (cTemp)->R_E_C_N_O_, ;
                           aBaixa, IIf(lOk, "Baixa realizada com sucesso", cErro), "GLHSAP05")

                (cTemp)->(DbSkip())
            EndDo

            If !lAchou
                cLog += "NAO ENCONTRADO - " + cType + " - Registro: " + cChave + " (chave nao bate | titulo sem saldo | Já Baixado)" + CRLF

                //Log na ZZL (04 = Baixa Receber)
                U_GLH08LOG("04", "2", "Titulo nao encontrado (chave nao bate, sem saldo ou ja baixado)", ;
                           "SE1", "", cChave, 0, "", "", "GLHSAP05")
            EndIf

            (cTemp)->(DbCloseArea())

        ElseIf cType == "PAY"

            //Títulos a pagar da chave que ainda possuem saldo
            cQuery := "SELECT * FROM " + RetSqlName("SE2") + " "
            cQuery += "WHERE E2_FILIAL+E2_PREFIXO+E2_NUM+E2_PARCELA+E2_TIPO+E2_FORNECE+E2_LOJA = '" + cChave + "' "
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
                //Baixa pelo saldo total, motivo DEB no banco 001
                AAdd(aBaixa, {"AUTMOTBX"    , "DEB"              , Nil})
                AAdd(aBaixa, {"AUTBANCO"    , "001"              , Nil})
                AAdd(aBaixa, {"AUTAGENCIA"  , "AG001"            , Nil})
                AAdd(aBaixa, {"AUTCONTA"    , "CTA001"           , Nil})
                AAdd(aBaixa, {"AUTDTBAIXA"  , dDataBase          , Nil})
                AAdd(aBaixa, {"AUTDTCREDITO", dDataBase          , Nil})
                AAdd(aBaixa, {"AUTHIST"     , "BAIXA TESTE"      , Nil})
                AAdd(aBaixa, {"AUTJUROS"    , 0                  , Nil})
                AAdd(aBaixa, {"AUTVLRPG"    , (cTemp)->E2_SALDO  , Nil})

                lMsErroAuto := .F.

                MSExecAuto({|x,y| Fina080(x,y)}, aBaixa, 3) //Operação a ser realizada (3 = Baixa, 5 = cancelamento, 6 = Exclusão)

                lOk   := !lMsErroAuto
                cErro := ""

                If lMsErroAuto
                    aErro := GetAutoGRLog()
                    For nI := 1 To Len(aErro)
                        cErro += aErro[nI] + CRLF
                    Next nI
                    cLog += "ERRO - " + cType + " - Registro: " + cChave + CRLF + cErro + CRLF
                Else
                    cLog += "OK   - " + cType + " - Baixa realizada com sucesso para o registro: " + cChave + CRLF
                EndIf

                //Log na ZZL (05 = Baixa Pagar)
                U_GLH08LOG("05", IIf(lOk, "1", "2"), IIf(lOk, "Baixa realizada com sucesso", cErro), ;
                           "SE2", (cTemp)->E2_FILIAL, cChave, (cTemp)->R_E_C_N_O_, ;
                           aBaixa, IIf(lOk, "Baixa realizada com sucesso", cErro), "GLHSAP05")

                (cTemp)->(DbSkip())
            EndDo

            If !lAchou
                cLog += "NAO ENCONTRADO - " + cType + " - Registro: " + cChave + " (chave nao bate ou titulo sem saldo | Já Baixado)" + CRLF

                //Log na ZZL (05 = Baixa Pagar)
                U_GLH08LOG("05", "2", "Titulo nao encontrado (chave nao bate, sem saldo ou ja baixado)", ;
                           "SE2", "", cChave, 0, "", "", "GLHSAP05")
            EndIf

            (cTemp)->(DbCloseArea())

        Else

            cLog += "TIPO INVALIDO - [" + cType + "] - Registro: " + cChave + CRLF

        Endif

        (cAliasKey)->(DbSkip())
    EndDo

    (cAliasKey)->(DbCloseArea())

    RestArea(aArea)

    If Empty(cLog)
        cLog := "Nenhum registro encontrado para processar." + CRLF
    EndIf

    //Grava o log em C:\temp e exibe em tela quando houver interface
    MemoWrite("C:\temp\GLHSAP05_" + DtoS(Date()) + "_" + StrTran(Time(), ":", "") + ".txt", cLog)

    If !IsBlind()
        SHOWLOG(cLog)
    EndIf

Return
