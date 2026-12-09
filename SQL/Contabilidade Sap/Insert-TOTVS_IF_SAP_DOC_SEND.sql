/*==========================================================
Carga da tabela de interface SAP
Origem : banco PROTHEUS_SAP     (CT2 x SE1 / SE2 via CV3)
Destino: banco PROTHEUS_SAP_EAI (dbo.TOTVS_IF_SAP_DOC_SEND)

Lançamentos de partida dobrada são quebrados em duas linhas:
   DC = '1' -> linha de débito
   DC = '2' -> linha de crédito
Datas são gravadas como texto AAAAMMDD (ex.: 20260930)
Envia só títulos em aberto (E1_SALDO / E2_SALDO > 0)
=============================================================*/

USE PROTHEUS_SAP;

WITH RASTRO AS (
    -- Ligação lançamento contábil (CT2) -> registro de origem
    SELECT
        CT2REC = TRY_CAST(LTRIM(RTRIM(CV3.CV3_RECDES)) AS INT),
        TABORI = CV3.CV3_TABORI,
        RECORI = TRY_CAST(LTRIM(RTRIM(CV3.CV3_RECORI)) AS INT)
    FROM CV3010 CV3
    WHERE CV3.D_E_L_E_T_ = ' '
      AND CV3.CV3_TABORI IN ('SE1', 'SE2', 'SE5')
      AND LTRIM(RTRIM(CV3.CV3_RECDES)) <> ''
),
TITULOS AS (
    -- Inclusão de título a receber
    SELECT R.CT2REC, TIPO = 'REC', SE1REC = R.RECORI, SE2REC = CAST(NULL AS INT)
    FROM RASTRO R
    WHERE R.TABORI = 'SE1'

    UNION ALL
    -- Inclusão de título a pagar
    SELECT R.CT2REC, 'PAY', NULL, R.RECORI
    FROM RASTRO R
    WHERE R.TABORI = 'SE2'

    UNION ALL
    -- Baixas a receber (contabilizadas pela SE5)
    SELECT R.CT2REC, 'REC', SE1.R_E_C_N_O_, NULL
    FROM RASTRO R
    INNER JOIN SE5010 SE5 ON SE5.R_E_C_N_O_ = R.RECORI AND SE5.D_E_L_E_T_ = ' '
    INNER JOIN SE1010 SE1 ON SE1.D_E_L_E_T_ = ' '
                         AND SE1.E1_FILIAL  = SE5.E5_FILIAL
                         AND SE1.E1_PREFIXO = SE5.E5_PREFIXO
                         AND SE1.E1_NUM     = SE5.E5_NUMERO
                         AND SE1.E1_PARCELA = SE5.E5_PARCELA
                         AND SE1.E1_TIPO    = SE5.E5_TIPO
                         AND SE1.E1_CLIENTE = SE5.E5_CLIFOR
                         AND SE1.E1_LOJA    = SE5.E5_LOJA
    WHERE R.TABORI = 'SE5'
      AND SE5.E5_RECPAG = 'R'

    UNION ALL
    -- Baixas a pagar (contabilizadas pela SE5)
    SELECT R.CT2REC, 'PAY', NULL, SE2.R_E_C_N_O_
    FROM RASTRO R
    INNER JOIN SE5010 SE5 ON SE5.R_E_C_N_O_ = R.RECORI AND SE5.D_E_L_E_T_ = ' '
    INNER JOIN SE2010 SE2 ON SE2.D_E_L_E_T_ = ' '
                         AND SE2.E2_FILIAL  = SE5.E5_FILIAL
                         AND SE2.E2_PREFIXO = SE5.E5_PREFIXO
                         AND SE2.E2_NUM     = SE5.E5_NUMERO
                         AND SE2.E2_PARCELA = SE5.E5_PARCELA
                         AND SE2.E2_TIPO    = SE5.E5_TIPO
                         AND SE2.E2_FORNECE = SE5.E5_CLIFOR
                         AND SE2.E2_LOJA    = SE5.E5_LOJA
    WHERE R.TABORI = 'SE5'
      AND SE5.E5_RECPAG = 'P'
)
-- INSERT INTO PROTHEUS_SAP_EAI.dbo.TOTVS_IF_SAP_DOC_SEND (
--     IFNUM, IFITM, TASK, BUKRS, BELNR, GJAHR, BUZEI, BLART, BLDAT, BUDAT,
--     MONAT, CPUDT, CPUTM, XBLNR, BKTXT, WAERS, USERNAME, BRNCH, BSCHL, SHKZG,
--     FISTL, MWSKZ, DMBTR, WRBTR, ZUONR, SGTXT, KOSTL, PRCTR, KOART, HKONT,
--     ANLN1, ZFBDT, ZTERM, ZBD1T, ZLSCH, XREF1, XREF2, XREF3, ZLSPR, AUFNR,
--     WWSTC, KNDNR, WWBLN, WWPOD, WWPOA, WWVIN, WWTRK, STGRD, STBUD, BKTXT2,
--     KUNNR, WWKOS, FILIAL, DATA, LOTE, SBLOTE, DOC, ITEM, DC, TYPE,
--     VALOR, DEBITO, CREDIT, CCUSTO, HIST, MOEDA, CODBAR, CODCLI, ZZLOJC, CODFOR,
--     ZZLOJF, DUEDATE, DOCDATE, STATUS, XFLUIGNUM, CT2_KEY, LASTDATE, LASTTIME, E_RESULT, E_MESSAGE,
--     VALOR_LC, SENDYN
-- )
SELECT DISTINCT
    /* 1 */ IFNUM     = 'TOT' + CALC.CHAVE,
    /* 2 */ IFITM     = CT2.CT2_LINHA,--RIGHT(REPLICATE('0', 3) + CAST(ROW_NUMBER() OVER (ORDER BY CALC.CHAVE) AS VARCHAR(20)), 3),
    /* 3 */ TASK      = '1',
    /* 4 */ BUKRS     = 'BR10',
    /* 5 */ BELNR     = '',
    /* 6 */ GJAHR     = '',
    /* 7 */ BUZEI     = CT2.CT2_LINHA,
    /* 8 */ BLART     = 'FT',
    /* 9 */ BLDAT     = CALC.DT_EMIS,
    /*10 */ BUDAT     = CALC.DT_LANC,
    /*11 */ MONAT     = SUBSTRING(CALC.DT_LANC, 5, 2),
    /*12 */ CPUDT     = '',
    /*13 */ CPUTM     = '',
    /*14 */ XBLNR     = LEFT(CALC.CT2KEY, 16),
    /*15 */ BKTXT     = LEFT(CALC.HIST, 25),
    /*16 */ WAERS     = 'BRL',
    /*17 */ USERNAME  = '',
    /*18 */ BRNCH     = CT2.CT2_FILIAL,
    /*19 */ BSCHL     = '',                                  -- VERIFICAR
    /*20 */ SHKZG     = CASE LADO.DC WHEN '1' THEN 'S' ELSE 'H' END,
    /*21 */ FISTL     = LEFT(LADO.CCUSTO, 10),               -- VERIFICAR
    /*22 */ MWSKZ     = '',                                  -- VERIFICAR (era 'n/a', mas o campo só tem 2 posições)
    /*23 */ DMBTR     = CALC.VALOR,
    /*24 */ WRBTR     = CALC.VALOR,
    /*25 */ ZUONR     = '',
    /*26 */ SGTXT     = LEFT(CALC.HIST, 50),
    /*27 */ KOSTL     = LEFT(LADO.CCUSTO, 10),
    /*28 */ PRCTR     = '',
    /*29 */ KOART     = '',                                  -- VERIFICAR
    /*30 */ HKONT     = '',                                  -- VERIFICAR
    /*31 */ ANLN1     = '',
    /*32 */ ZFBDT     = CALC.DT_BAIXA,                       -- VERIFICAR
    /*33 */ ZTERM     = '',
    /*34 */ ZBD1T     = NULL,                                -- VERIFICAR (campo numérico, não aceita data)
    /*35 */ ZLSCH     = '',
    /*36 */ XREF1     = '',
    /*37 */ XREF2     = '',
    /*38 */ XREF3     = '',
    /*39 */ ZLSPR     = '',
    /*40 */ AUFNR     = '',
    /*41 */ WWSTC     = '',
    /*42 */ KNDNR     = '',
    /*43 */ WWBLN     = '',
    /*44 */ WWPOD     = '',
    /*45 */ WWPOA     = '',
    /*46 */ WWVIN     = '',
    /*47 */ WWTRK     = '',
    /*48 */ STGRD     = '',
    /*49 */ STBUD     = '',
    /*50 */ BKTXT2    = '',
    /*51 */ KUNNR     = '',
    /*52 */ WWKOS     = '',
    /*53 */ FILIAL    = CT2.CT2_FILIAL,
    /*54 */ DATA      = CALC.DT_LANC,
    /*55 */ LOTE      = CT2.CT2_LOTE,
    /*56 */ SBLOTE    = CT2.CT2_SBLOTE,
    /*57 */ DOC       = CT2.CT2_DOC,
    /*58 */ ITEM      = CT2.CT2_LINHA,
    /*59 */ DC        = LADO.DC,
    /*60 */ TYPE      = T.TIPO,
    /*61 */ VALOR     = CALC.VALOR,
    /*62 */ DEBITO    = CASE LADO.DC WHEN '1' THEN LADO.CONTA ELSE '' END,
    /*63 */ CREDIT    = CASE LADO.DC WHEN '2' THEN LADO.CONTA ELSE '' END,
    /*64 */ CCUSTO    = LADO.CCUSTO,
    /*65 */ HIST      = LEFT(CALC.HIST, 150),
    /*66 */ MOEDA     = CASE CT2.CT2_MOEDLC WHEN '01' THEN 'BRL' ELSE CT2.CT2_MOEDLC END,
    /*67 */ CODBAR    = LTRIM(RTRIM(CASE T.TIPO WHEN 'REC' THEN SE1.E1_CODBAR ELSE SE2.E2_CODBAR END)),
    /*68 */ CODCLI    = SE1.E1_CLIENTE,
    /*69 */ ZZLOJC    = SE1.E1_LOJA,
    /*70 */ CODFOR    = SE2.E2_FORNECE,
    /*71 */ ZZLOJF    = SE2.E2_LOJA,
    /*72 */ DUEDATE   = CALC.DT_BAIXA,
    /*73 */ DOCDATE   = CALC.DT_EMIS,
    /*74 */ STATUS    = '',
    /*75 */ XFLUIGNUM = LTRIM(RTRIM(SE1.E1_ZZFLUIG)),
    /*76 */ CT2_KEY   = LEFT(CALC.CT2KEY, 200),
    /*77 */ LASTDATE  = CONVERT(VARCHAR(8), GETDATE(), 112),              -- AAAAMMDD
    /*78 */ LASTTIME  = REPLACE(CONVERT(VARCHAR(8), GETDATE(), 108), ':', ''), -- HHMMSS
    /*79 */ E_RESULT  = '',
    /*80 */ E_MESSAGE = '',
    /*81 */ VALOR_LC  = CALC.VALOR,
FROM TITULOS T
INNER JOIN CT2010 CT2 ON CT2.R_E_C_N_O_ = T.CT2REC
                     AND CT2.D_E_L_E_T_ = ' '
                     AND CT2.CT2_TPSALD = '1'           -- saldo real
-- Quebra do lançamento: uma linha por lado (débito / crédito)
CROSS APPLY (
    VALUES
        ('1', LTRIM(RTRIM(CT2.CT2_DEBITO)), LTRIM(RTRIM(CT2.CT2_CCD))),
        ('2', LTRIM(RTRIM(CT2.CT2_CREDIT)), LTRIM(RTRIM(CT2.CT2_CCC)))
) AS LADO (DC, CONTA, CCUSTO)
LEFT JOIN SE1010 SE1  ON SE1.R_E_C_N_O_ = T.SE1REC AND SE1.D_E_L_E_T_ = ' '
LEFT JOIN SE2010 SE2  ON SE2.R_E_C_N_O_ = T.SE2REC AND SE2.D_E_L_E_T_ = ' '
-- Cálculos usados em mais de uma coluna (escritos uma vez só)
CROSS APPLY (
    SELECT
        CHAVE    = CT2.CT2_FILIAL + CT2.CT2_DATA + CT2.CT2_LOTE + CT2.CT2_SBLOTE + CT2.CT2_DOC,
        -- Datas no formato AAAAMMDD (ex.: 20260930)
        DT_LANC  = CONVERT(VARCHAR(8), TRY_CONVERT(date, NULLIF(LTRIM(RTRIM(CT2.CT2_DATA)), ''), 112), 112),
        DT_EMIS  = CONVERT(VARCHAR(8), TRY_CONVERT(date, NULLIF(LTRIM(RTRIM(CASE T.TIPO WHEN 'REC' THEN SE1.E1_EMISSAO ELSE SE2.E2_EMISSAO END)), ''), 112), 112),
        DT_BAIXA = CONVERT(VARCHAR(8), TRY_CONVERT(date, NULLIF(LTRIM(RTRIM(CASE T.TIPO WHEN 'REC' THEN SE1.E1_BAIXA   ELSE SE2.E2_BAIXA   END)), ''), 112), 112),
        VALOR    = CAST(CT2.CT2_VALOR AS decimal(16,2)),
        HIST     = LTRIM(RTRIM(CT2.CT2_HIST)),
        CT2KEY   = LTRIM(RTRIM(CT2.CT2_KEY))
) AS CALC
WHERE CT2.CT2_DATA BETWEEN '20261001' AND '20261031'  -- filtro de período
  AND LADO.CONTA <> ''                                 -- descarta o lado sem conta
  -- Só títulos em aberto (com saldo)
  AND ( (T.TIPO = 'REC' AND SE1.E1_SALDO > 0)
     OR (T.TIPO = 'PAY' AND SE2.E2_SALDO > 0) );