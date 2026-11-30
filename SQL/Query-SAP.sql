

	--SELECT * FROM TOTVS_IF_SAP_DOC_SEND

/*==========================================================
Consulta CT2 x SE1 / SE2  (via rastreamento contábil CV3)
Lançamentos de partida dobrada (DEBITO e CREDIT preenchidos)
são quebrados em duas linhas:
   DC = '1' -> linha de débito
   DC = '2' -> linha de crédito
Ajuste o sufixo de empresa (010) conforme o seu ambiente
=============================================================*/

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
SELECT DISTINCT
    IFNUM     = 'TOT'+ CT2.CT2_FILIAL + CT2.CT2_DATA + CT2.CT2_LOTE + CT2.CT2_SBLOTE + CT2.CT2_DOC,
	IFITM     = ROW_NUMBER() OVER (ORDER BY CT2.CT2_FILIAL + CT2.CT2_DATA + CT2.CT2_LOTE + CT2.CT2_SBLOTE + CT2.CT2_DOC),
	TASK      = '1',
    BUKRS     = 'BR10',
	BELNR     = '',
	GJAHR     = '',
	BUZEI     = CT2.CT2_LINHA,
	BLART     = 'FT',
	BLDATE    = TRY_CONVERT(date, NULLIF(LTRIM(RTRIM(CASE T.TIPO WHEN 'REC' THEN SE1.E1_EMISSAO ELSE SE2.E2_EMISSAO END)), ''), 112),
    BUDAT     = TRY_CONVERT(date, NULLIF(LTRIM(RTRIM(CT2.CT2_DATA)), ''), 112),
    MONAT     = MONTH(TRY_CONVERT(date, NULLIF(LTRIM(RTRIM(CT2.CT2_DATA)), ''), 112)),
	CPUDT     = '',
	CPUTM     = '',
	XBLNR     = LTRIM(RTRIM(CT2.CT2_KEY)),
	BKTXT     = LTRIM(RTRIM(CT2.CT2_HIST)),
	LOTE      = CT2.CT2_LOTE,
    SBLOTE    = CT2.CT2_SBLOTE,
    DOC       = CT2.CT2_DOC,
    WAERS     = 'BRL',
	USERNAME  = '',
	BRNCH     = CT2.CT2_FILIAL,
	BSCHL     = '', -- VERIFICAR
	SHKZG     = CASE LADO.DC WHEN '1' THEN 'S' ELSE 'H' END,
	FISTL     = LADO.CCUSTO, -- VERIFICAR
	MWSKZ     = 'n/a',
	DMBTR     = CAST(CT2.CT2_VALOR AS decimal(16,2)),
	WRBTR     = CAST(CT2.CT2_VALOR AS decimal(16,2)),
	ZUONR     = '',
	SGTXT     = LTRIM(RTRIM(CT2.CT2_HIST)),
	KOSTL     = LADO.CCUSTO,
	PRCTR     = '',
	KOART     = '', --VERIFICAR
	HKONT     = '', --VERIFICAR
	PARTNER   = '', --VERIFICAR
	ANLN1     = '',
	ZFBDT     = TRY_CONVERT(date, NULLIF(LTRIM(RTRIM(CASE T.TIPO WHEN 'REC' THEN SE1.E1_BAIXA ELSE SE2.E2_BAIXA END)), ''), 112), --VERIFICAR
	ZTERM     = '',
	ZBD1T     = TRY_CONVERT(date, NULLIF(LTRIM(RTRIM(CASE T.TIPO WHEN 'REC' THEN SE1.E1_BAIXA ELSE SE2.E2_BAIXA END)), ''), 112), --VERIFICAR
	ZLSCH     = '',
    XREF1     = '',    
    XREF2     = '',
    XREF3     = '',
    ZLSPR     = '',
    AUFNR     = '',
	WWSTC     = '',
	KNDNR     = '',
	WWVDR     = '',
	WWBLN     = '',
	WWPOD     = '',
	WWPOA     = '',
	WWVIN     = '',
	WWTRK     = '',
	STGRD     = '',
	STBUD     = '',
	BKTXT2    = '',
	KUNNR     = '',
	WWKOS     = ''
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
WHERE CT2.CT2_DATA BETWEEN '20261001' AND '20261031'  -- filtro de período (recomendado)
  AND LADO.CONTA <> ''                                 -- descarta o lado sem conta
ORDER BY IFNUM, BLDATE
