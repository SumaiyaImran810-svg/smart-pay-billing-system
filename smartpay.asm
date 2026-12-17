; ==================================================================
;  SMART PAY BILLING SYSTEM  -  COAL (CEN325) Semester Project
;  Language : MASM (x86) + Irvine32 library
;  Modules  : 1 Manage Products (stock)   2 Product Billing
;             3 Tax & Discount           4 Payment Processing
;             5 Refund Management        6 Receipt Generation
;             7 Transaction History      8 Exit
;
;  DATA FILE: everything is saved to smartpay.dat after each change and
;  re-loaded before each menu choice, so the website (server.js) and this
;  program always share the same products and transactions.
;  >>> Put the FULL path of smartpay.dat in 'fileName' below (data section).
;
;  Money is whole rupees. Every amount is kept inside the signed
;  16-bit range (0..32767) with overflow checks (JO / JC / JA).
;  Status flags per transaction (one BYTE) use AND / OR / XOR / NOT:
;       bit0 = PAID   bit1 = PENDING   bit2 = FAILED   bit3 = REFUNDED
; ==================================================================
INCLUDE c:\Users\User\.vscode\extensions\istareatscreens.masm-runner-1.0.0\native\irvine\Irvine32.inc

MAXTX       EQU 20              ; max transactions kept in history
MAXPROD     EQU 20              ; max products in the catalog
DBSIZE      EQU 2836            ; bytes in the shared data block
MAGICNUM     EQU 53504159h       ; 'SPAY' - marks a valid data file
MAXITEMS    EQU 5               ; max products on one bill
MAXAMT      EQU 32767           ; signed 16-bit upper limit

ST_PAID     EQU 00000001b
ST_PENDING  EQU 00000010b
ST_FAILED   EQU 00000100b
ST_REFUNDED EQU 00001000b

.data

titleMsg BYTE 0dh,0ah,"========== SMART PAY BILLING SYSTEM ==========",0dh,0ah,0
menuMsg BYTE \
"1. Manage Products (Add / Restock)",0dh,0ah,\
"2. Generate New Bill",0dh,0ah,\
"3. Calculate Tax & Discount (view a bill)",0dh,0ah,\
"4. Process Payment",0dh,0ah,\
"5. Manage Refund",0dh,0ah,\
"6. Print Receipt",0dh,0ah,\
"7. View Transaction History",0dh,0ah,\
"8. Exit",0dh,0ah,\
"Enter Choice: ",0

; ---------- prompts ----------
msgProdID   BYTE "Enter Product ID (0 = finish / cancel): ",0
msgAddProd  BYTE "1 = Add / Restock a product, 0 = Back: ",0
msgStock    BYTE "Enter Stock Quantity: ",0
msgRestock  BYTE "Product already exists. Enter quantity to ADD to stock: ",0
msgPrice    BYTE "Enter Unit Price (Rs.): ",0
msgQty      BYTE "Enter Quantity: ",0
msgMore     BYTE "Add another item? (1 = Yes, 0 = No): ",0
msgPay      BYTE "Enter Amount Paid: ",0
msgRefund   BYTE "Enter Refund Amount: ",0
msgTxNo1    BYTE "Enter Transaction No. (1-",0
msgTxNo2    BYTE "): ",0

; ---------- labels (dot leaders) ----------
sItemTot    BYTE "   Item total ............ ",0
sPriceLbl   BYTE "   Unit price ............ ",0
sAvailLbl   BYTE "   Available stock ....... ",0
sSub        BYTE "Product subtotal ........ ",0
sDisc       BYTE "Discount ................ ",0
sTax        BYTE "Tax (10%) ............... ",0
sFinal      BYTE "Final bill .............. ",0
sPaid       BYTE "Amount paid ............. ",0
sChange     BYTE "Change returned ......... ",0
sRemain     BYTE "Remaining balance ....... ",0
sDue        BYTE "Amount due .............. ",0
sRefable    BYTE "Refundable amount ....... ",0
sRefDone    BYTE "Refund processed ........ ",0
sRefTotal   BYTE "Total refunded .......... ",0
sNet        BYTE "Adjusted balance ........ ",0
sStatus     BYTE "Payment status .......... ",0
sRs         BYTE "Rs. ",0

msgSaved    BYTE "Bill saved as Transaction No. ",0
msgRcptTx   BYTE "Transaction No. ",0
sItemID     BYTE "  Product ID ",0
sColon      BYTE ": ",0
sTimes      BYTE " x ",0
sEquals     BYTE " = ",0
sTab        BYTE 9,0
sLine       BYTE "----------------------------------------",0dh,0ah,0
sProdHead   BYTE "ID",9,"Name",9,9,"Unit Price",9,"Stock",0dh,0ah,0
histHead    BYTE "No.",9,"Final Bill",9,"Paid",9,9,"Status",9,9,"Flags",0dh,0ah,0

; ---------- status words / banners ----------
sPending    BYTE "PENDING",0
sCompleted  BYTE "COMPLETED",0
sFailed     BYTE "FAILED",0
sRefunded   BYTE "REFUNDED",0
sPartRef    BYTE "PART-REFUNDED",0
bPending    BYTE "          *** Payment Pending ***",0dh,0ah,0
bSuccess    BYTE "          *** Payment Successful ***",0dh,0ah,0
bFailed     BYTE "          *** Payment Failed ***",0dh,0ah,0
bRefund     BYTE "          *** Refund Processed ***",0dh,0ah,0

; pointer tables (indexed by status code 0..4)
statusLabel DWORD OFFSET sPending, OFFSET sCompleted, OFFSET sFailed, OFFSET sRefunded, OFFSET sPartRef
bannerTbl   DWORD OFFSET bPending, OFFSET bSuccess,   OFFSET bFailed, OFFSET bRefund,   OFFSET bRefund

; ---------- messages ----------
msgSuccess   BYTE "          *** Payment Successful ***",0dh,0ah,0
msgInsuff    BYTE "          *** Insufficient Payment ***",0dh,0ah,0
msgPayFailed BYTE "          *** Payment Failed (invalid amount) ***",0dh,0ah,0
msgInvalid   BYTE "Error: invalid input. Enter a whole number.",0dh,0ah,0
msgNeg       BYTE "Error: negative values are not allowed.",0dh,0ah,0
msgZero      BYTE "Error: value must be greater than zero.",0dh,0ah,0
msgOver      BYTE "Error: value exceeds the 16-bit limit (32767).",0dh,0ah,0
msgOverflow  BYTE "Error: overflow! Bill would exceed 32767. Re-enter the quantity.",0dh,0ah,0
msgFull      BYTE "Error: transaction history is full (20 records).",0dh,0ah,0
msgMaxItems  BYTE "Maximum of 5 items reached.",0dh,0ah,0
msgName      BYTE "Enter Product Name (max 15 characters): ",0
sNameLbl     BYTE "   Product ............... ",0
msgConflict  BYTE "NOTE: the data was changed by the website. Latest data loaded - please repeat your last action.",0dh,0ah,0
msgSaveFail  BYTE "Error: could not write the data file. Check the path in 'fileName'.",0dh,0ah,0
msgStockGone BYTE "Stock changed while billing - this bill was NOT saved. Generate it again (option 2).",0dh,0ah,0
msgNoDraft   BYTE "No bill generated yet. Use option 2 first.",0dh,0ah,0
msgNoProd    BYTE "No products yet. Use option 1 (Manage Products) first.",0dh,0ah,0
msgProdEmpty BYTE "No products in the catalog yet.",0dh,0ah,0
msgProdFull  BYTE "Error: product catalog is full (20 products).",0dh,0ah,0
msgNotFound  BYTE "Error: product ID not found in catalog.",0dh,0ah,0
msgOutStock  BYTE "Sorry, this product is OUT OF STOCK.",0dh,0ah,0
msgOnly1     BYTE "Only ",0
msgOnly2     BYTE " available in stock. Enter a smaller quantity.",0dh,0ah,0
msgStockOver BYTE "Error: stock would exceed 32767.",0dh,0ah,0
msgProdSaved BYTE "Product saved. Stock now: ",0
msgCancel    BYTE "Bill cancelled (no items added).",0dh,0ah,0
msgOnWeb     BYTE "This bill is now saved and visible on the website.",0dh,0ah,0
msgRestocked BYTE "Stock returned to the catalog (full refund).",0dh,0ah,0
msgNoTx      BYTE "No transactions yet. Generate a bill first.",0dh,0ah,0
msgBadTx     BYTE "Error: invalid transaction number.",0dh,0ah,0
msgAlreadyPd BYTE "This bill is already paid in full.",0dh,0ah,0
msgRefNotPd  BYTE "Refund not allowed: bill is not paid in full.",0dh,0ah,0
msgRefNone   BYTE "Nothing left to refund on this transaction.",0dh,0ah,0
msgRefExceed BYTE "Error: refund is more than the refundable amount.",0dh,0ah,0
msgBadChoice BYTE "Invalid choice. Please enter 1 to 8.",0dh,0ah,0
msgHistEmpty BYTE "No transactions recorded yet.",0dh,0ah,0
msgBye       BYTE "Thank you for using Smart Pay. Goodbye!",0dh,0ah,0

; ---------- working variables ----------
choice      DWORD ?
baseOff     DWORD 0             ; byte offset of the draft bill's first item
itemIdx     DWORD 0
runSub      DWORD 0             ; running subtotal of the draft bill
draftReady  DWORD 0             ; 1 = bill generated, waiting for option 2
tmpId       DWORD 0
tmpPrice    DWORD 0
tmpQty      DWORD 0
tmpLine     DWORD 0
selTx       DWORD 0
discount    DWORD 0
taxable     DWORD 0
tax         DWORD 0
finalBill   DWORD 0
changeAmt   SDWORD 0
refundAmt   SDWORD 0            ; stored negative (NEG)
refundable  DWORD 0
selProd     DWORD 0
inDraft     DWORD 0             ; qty of this product already on the draft bill
avail       DWORD 0             ; stock still available for this item

; ==================================================================
;  SHARED DATA BLOCK  (written to / read from smartpay.dat as-is)
;  Order and sizes MUST match server.js (total = DBSIZE bytes)
; ==================================================================
dbMagic     DWORD MAGICNUM
dbRev       DWORD 0             ; revision number, +1 on every save
prodCount   DWORD 0
txCount     DWORD 0
prodId      DWORD MAXPROD DUP(0)
prodPrice   DWORD MAXPROD DUP(0)
prodStock   DWORD MAXPROD DUP(0)
txItemCnt   DWORD MAXTX DUP(0)
txItemId    DWORD MAXTX*MAXITEMS DUP(0)
txItemPrice DWORD MAXTX*MAXITEMS DUP(0)
txItemQty   DWORD MAXTX*MAXITEMS DUP(0)
txItemLine  DWORD MAXTX*MAXITEMS DUP(0)
txSub       DWORD MAXTX DUP(0)
txDisc      DWORD MAXTX DUP(0)
txTax       DWORD MAXTX DUP(0)
txFinal     DWORD MAXTX DUP(0)
txPaid      DWORD MAXTX DUP(0)
txRefunded  DWORD MAXTX DUP(0)
txTime      DWORD MAXTX DUP(0)  ; set by the website, 0 = created in console
prodName    BYTE  MAXPROD*16 DUP(0)
txStatus    BYTE  MAXTX DUP(0)
dbEnd       BYTE  0             ; (not saved) end marker

; ---------- draft bill (not shared, lives only in this program) ----------
dCount      DWORD 0
dId         DWORD MAXITEMS DUP(0)
dPrice      DWORD MAXITEMS DUP(0)
dQty        DWORD MAXITEMS DUP(0)
dLine       DWORD MAXITEMS DUP(0)
stockBak    DWORD MAXPROD DUP(0)

; ---------- file handling ----------
; >>> Must be the SAME file the server uses (server.js prints "Data file: ...").
; >>> server.js sits in C:\Users\User\Desktop\coalp, so this path matches it.
fileName    BYTE "C:\Users\User\Desktop\coalp\smartpay.dat",0
hFile       DWORD 0
bytesRead   DWORD 0
fileBuf     BYTE DBSIZE+64 DUP(0)
nameBuf     BYTE 16 DUP(0)

.code

; ------------------------------------------------------------------
; WriteMoney : prints EAX (unsigned) as  "Rs. 4,950"
; ------------------------------------------------------------------
WriteMoney PROC
    push eax
    push ebx
    push edx
    mov edx,OFFSET sRs
    call WriteString
    cmp eax,1000
    jb WM_Small
    xor edx,edx
    mov ebx,1000
    div ebx                     ; EAX = thousands, EDX = remainder
    call WriteDec
    mov al,','
    call WriteChar
    mov eax,edx
    cmp eax,100
    jae WM_NoPad
    push eax
    mov al,'0'
    call WriteChar
    pop eax
    cmp eax,10
    jae WM_NoPad
    push eax
    mov al,'0'
    call WriteChar
    pop eax
WM_NoPad:
    call WriteDec
    jmp WM_Done
WM_Small:
    call WriteDec
WM_Done:
    pop edx
    pop ebx
    pop eax
    ret
WriteMoney ENDP

; ------------------------------------------------------------------
; WriteSMoney : prints EAX (signed). Negative -> "-Rs. 500"
; ------------------------------------------------------------------
WriteSMoney PROC
    push eax
    cmp eax,0
    jge WS_Pos
    push eax
    mov al,'-'
    call WriteChar
    pop eax
    neg eax
WS_Pos:
    call WriteMoney
    pop eax
    ret
WriteSMoney ENDP

; ------------------------------------------------------------------
; ReadPositive : EDX = prompt.  Returns EAX = 1..32767, CF = 0
;                invalid / negative / zero / too large -> CF = 1
; ------------------------------------------------------------------
ReadPositive PROC
    call WriteString
    call ReadInt
    jo RP_Bad                   ; OF set by ReadInt = not a number
    cmp eax,0
    js RP_Neg                   ; SF -> negative
    jz RP_Zero                  ; ZF -> zero
    cmp eax,MAXAMT
    ja RP_Over                  ; above 16-bit limit
    clc
    ret
RP_Bad:
    mov edx,OFFSET msgInvalid
    jmp RP_Err
RP_Neg:
    mov edx,OFFSET msgNeg
    jmp RP_Err
RP_Zero:
    mov edx,OFFSET msgZero
    jmp RP_Err
RP_Over:
    mov edx,OFFSET msgOver
RP_Err:
    call WriteString
    stc
    ret
ReadPositive ENDP

; ------------------------------------------------------------------
; SelectTx : asks for a transaction number.
;            Returns EBX = 0-based index, CF = 0   (CF = 1 on error)
; ------------------------------------------------------------------
SelectTx PROC
    cmp txCount,0
    je ST_None
    mov edx,OFFSET msgTxNo1
    call WriteString
    mov eax,txCount
    call WriteDec
    mov edx,OFFSET msgTxNo2
    call WriteString
    call ReadInt
    jo ST_Bad
    cmp eax,1
    jl ST_Bad
    cmp eax,txCount
    ja ST_Bad
    dec eax
    mov ebx,eax
    clc
    ret
ST_None:
    mov edx,OFFSET msgNoTx
    call WriteString
    stc
    ret
ST_Bad:
    mov edx,OFFSET msgBadTx
    call WriteString
    stc
    ret
SelectTx ENDP

; ------------------------------------------------------------------
; ReadFileToBuf : reads smartpay.dat into fileBuf.
;                 CF = 0 if the file is there and valid, CF = 1 otherwise
; ------------------------------------------------------------------
ReadFileToBuf PROC
    push eax
    push ecx
    push edx
    mov edx,OFFSET fileName
    call OpenInputFile
    cmp eax,INVALID_HANDLE_VALUE
    je RB_Fail
    mov hFile,eax
    mov edx,OFFSET fileBuf
    mov ecx,DBSIZE+64
    call ReadFromFile           ; EAX = handle in, bytes read out
    mov bytesRead,eax
    pushfd                      ; keep the CF from ReadFromFile
    mov eax,hFile
    call CloseFile
    popfd
    jc RB_Fail
    cmp bytesRead,DBSIZE
    jne RB_Fail
    cmp DWORD PTR fileBuf,MAGICNUM
    jne RB_Fail
    pop edx
    pop ecx
    pop eax
    clc
    ret
RB_Fail:
    pop edx
    pop ecx
    pop eax
    stc
    ret
ReadFileToBuf ENDP

; ApplyBuf : copies fileBuf into the live data block
ApplyBuf PROC
    push esi
    push edi
    push ecx
    cld
    mov esi,OFFSET fileBuf
    mov edi,OFFSET dbMagic
    mov ecx,DBSIZE
    rep movsb
    pop ecx
    pop edi
    pop esi
    ret
ApplyBuf ENDP

; ------------------------------------------------------------------
; LoadData : loads the latest data from smartpay.dat (if it exists)
; ------------------------------------------------------------------
LoadData PROC
    call ReadFileToBuf
    jc LD_End
    call ApplyBuf
LD_End:
    ret
LoadData ENDP

; ------------------------------------------------------------------
; SaveData : saves the data block to smartpay.dat. All registers kept.
;            CF = 0 saved.
;            CF = 1 NOT saved: the website changed the file first (its
;            data is loaded instead) or the file could not be written.
; ------------------------------------------------------------------
SaveData PROC
    pushad
    call ReadFileToBuf          ; has somebody else saved since we loaded?
    jc SV_Write
    mov eax,DWORD PTR fileBuf[4]
    cmp eax,dbRev
    je SV_Write
    call ApplyBuf               ; conflict: take the website's data
    mov edx,OFFSET msgConflict
    call WriteString
    popad
    stc
    ret
SV_Write:
    inc dbRev
    mov edx,OFFSET fileName
    call CreateOutputFile
    cmp eax,INVALID_HANDLE_VALUE
    je SV_Fail
    mov hFile,eax
    mov edx,OFFSET dbMagic
    mov ecx,DBSIZE
    call WriteToFile
    mov eax,hFile
    call CloseFile
    popad
    clc
    ret
SV_Fail:
    dec dbRev
    mov edx,OFFSET msgSaveFail
    call WriteString
    call LoadData               ; go back to what the file says
    popad
    stc
    ret
SaveData ENDP

; ------------------------------------------------------------------
; FindProduct : EAX = product ID.
;               Returns EBX = catalog index, CF = 0  (CF = 1 if not found)
; ------------------------------------------------------------------
FindProduct PROC
    push ecx
    mov ecx,prodCount
    cmp ecx,0
    je FP_No
    mov ebx,0
FP_Loop:
    cmp prodId[ebx*4],eax       ; indirect addressing through the ID array
    je FP_Yes
    inc ebx
    loop FP_Loop
FP_No:
    pop ecx
    stc
    ret
FP_Yes:
    pop ecx
    clc
    ret
FindProduct ENDP

; ------------------------------------------------------------------
; ShowProducts : prints the catalog (ID, price, stock)
; ------------------------------------------------------------------
ShowProducts PROC
    call Crlf
    cmp prodCount,0
    jne SP_Go
    mov edx,OFFSET msgProdEmpty
    call WriteString
    ret
SP_Go:
    mov edx,OFFSET sProdHead
    call WriteString
    mov ecx,prodCount
    mov ebx,0
SP_Loop:
    mov eax,prodId[ebx*4]
    call WriteDec
    mov edx,OFFSET sTab
    call WriteString
    mov edx,OFFSET prodName     ; name = 16-byte slot number EBX
    mov eax,ebx
    shl eax,4
    add edx,eax
    call WriteString
    mov edx,OFFSET sTab
    call WriteString
    mov edx,OFFSET sTab
    call WriteString
    mov eax,prodPrice[ebx*4]
    call WriteMoney
    mov edx,OFFSET sTab
    call WriteString
    mov eax,prodStock[ebx*4]
    call WriteDec
    call Crlf
    inc ebx
    loop SP_Loop
    ret
ShowProducts ENDP

; ==================================================================
;  MODULE 1 : MANAGE PRODUCTS  (add new product / restock)
; ==================================================================
ManageProducts PROC
MP_Top:
    call ShowProducts
    call Crlf
    mov edx,OFFSET msgAddProd
    call WriteString
    call ReadInt
    jo MP_End
    cmp eax,1
    jne MP_End

    mov edx,OFFSET msgProdID
    call WriteString
    call ReadInt
    jo MP_Bad
    cmp eax,0
    jle MP_Bad
    cmp eax,MAXAMT
    ja MP_Bad
    mov tmpId,eax
    call FindProduct
    jc MP_New

    mov selProd,ebx             ; existing product -> add stock
    mov edx,OFFSET msgRestock
    call ReadPositive
    jc MP_Top
    mov ebx,selProd
    add eax,prodStock[ebx*4]
    jc MP_StockOver
    cmp eax,MAXAMT
    ja MP_StockOver
    mov prodStock[ebx*4],eax
    jmp MP_Saved

MP_New:
    cmp prodCount,MAXPROD
    jb MP_NewOk
    mov edx,OFFSET msgProdFull
    call WriteString
    jmp MP_Top
MP_NewOk:
    mov edx,OFFSET msgPrice
    call ReadPositive
    jc MP_Top
    mov tmpPrice,eax
    mov edx,OFFSET msgStock
    call ReadPositive
    jc MP_Top
    mov tmpQty,eax

    mov edi,OFFSET nameBuf      ; clear the name buffer, then read the name
    mov ecx,16
    xor al,al
    cld
    rep stosb
    mov edx,OFFSET msgName
    call WriteString
    mov edx,OFFSET nameBuf
    mov ecx,15
    call ReadString

    mov ebx,prodCount
    mov eax,tmpQty
    mov prodStock[ebx*4],eax
    mov eax,tmpId
    mov prodId[ebx*4],eax
    mov eax,tmpPrice
    mov prodPrice[ebx*4],eax
    mov eax,ebx                 ; copy the 16-byte name into slot EBX
    shl eax,4
    mov edi,OFFSET prodName
    add edi,eax
    mov esi,OFFSET nameBuf
    mov ecx,16
    cld
    rep movsb
    inc prodCount

MP_Saved:
    call SaveData
    jc MP_Top
    mov edx,OFFSET msgProdSaved
    call WriteString
    mov eax,prodStock[ebx*4]
    call WriteDec
    call Crlf
    jmp MP_Top
MP_Bad:
    mov edx,OFFSET msgInvalid
    call WriteString
    jmp MP_Top
MP_StockOver:
    mov edx,OFFSET msgStockOver
    call WriteString
    jmp MP_Top
MP_End:
    ret
ManageProducts ENDP

; ------------------------------------------------------------------
; GetStatusCode : EBX = tx index.  Returns EAX
;   0 pending, 1 completed, 2 failed, 3 refunded, 4 part-refunded
; ------------------------------------------------------------------
GetStatusCode PROC
    movzx eax,txStatus[ebx]
    test al,ST_REFUNDED
    jz GC_NotRef
    mov eax,txRefunded[ebx*4]
    cmp eax,txFinal[ebx*4]
    jb GC_Part
    mov eax,3
    ret
GC_Part:
    mov eax,4
    ret
GC_NotRef:
    test al,ST_PAID
    jnz GC_Paid
    test al,ST_FAILED
    jnz GC_Fail
    xor eax,eax
    ret
GC_Paid:
    mov eax,1
    ret
GC_Fail:
    mov eax,2
    ret
GetStatusCode ENDP

; ShowStatus : prints the status word for tx EBX
ShowStatus PROC
    push eax
    push edx
    call GetStatusCode
    mov edx,statusLabel[eax*4]  ; indirect addressing through pointer table
    call WriteString
    pop edx
    pop eax
    ret
ShowStatus ENDP

; ==================================================================
;  MODULE 2 : PRODUCT BILLING  (catalog price, stock check, 5 items)
; ==================================================================
GenerateBill PROC
    call Crlf
    cmp txCount,MAXTX
    jb GB_Free
    mov edx,OFFSET msgFull
    call WriteString
    ret
GB_Free:
    cmp prodCount,0
    jne GB_HasProd
    mov edx,OFFSET msgNoProd
    call WriteString
    ret
GB_HasProd:
    mov itemIdx,0
    mov runSub,0
    mov draftReady,0

GB_Id:
    mov edx,OFFSET msgProdID
    call WriteString
    call ReadInt
    jo GB_BadId
    cmp eax,0
    js GB_BadId
    jz GB_Cancel                ; 0 = finish (or cancel if no items yet)
    cmp eax,MAXAMT
    ja GB_BadId
    mov tmpId,eax
    call FindProduct            ; look the product up in the catalog
    jnc GB_Found
    mov edx,OFFSET msgNotFound
    call WriteString
    jmp GB_Id
GB_BadId:
    mov edx,OFFSET msgInvalid
    call WriteString
    jmp GB_Id

GB_Found:
    mov selProd,ebx
    mov edx,OFFSET sNameLbl     ; show the product name
    call WriteString
    mov edx,OFFSET prodName
    mov eax,ebx
    shl eax,4
    add edx,eax
    call WriteString
    call Crlf
    mov eax,prodPrice[ebx*4]    ; price comes from the catalog
    mov tmpPrice,eax
    mov edx,OFFSET sPriceLbl
    call WriteString
    mov eax,tmpPrice
    call WriteMoney
    call Crlf

    mov inDraft,0               ; qty of this product already on the draft
    mov ecx,itemIdx
    cmp ecx,0
    je GB_NoPrev
    mov esi,0
GB_Scan:
    mov eax,dId[esi]
    cmp eax,tmpId
    jne GB_NextScan
    mov eax,dQty[esi]
    add inDraft,eax
GB_NextScan:
    add esi,4
    loop GB_Scan
GB_NoPrev:
    mov ebx,selProd
    mov eax,prodStock[ebx*4]
    sub eax,inDraft
    mov avail,eax
    cmp eax,0
    jne GB_InStock
    mov edx,OFFSET msgOutStock  ; available? no -> tell the customer
    call WriteString
    jmp GB_Id
GB_InStock:
    mov edx,OFFSET sAvailLbl
    call WriteString
    mov eax,avail
    call WriteDec
    call Crlf
GB_Qty:
    mov edx,OFFSET msgQty
    call ReadPositive
    jc GB_Qty
    cmp eax,avail
    jbe GB_QtyOk
    mov edx,OFFSET msgOnly1     ; asked for more than we have
    call WriteString
    mov eax,avail
    call WriteDec
    mov edx,OFFSET msgOnly2
    call WriteString
    jmp GB_Qty
GB_QtyOk:
    mov tmpQty,eax

    mov eax,tmpPrice
    mul tmpQty                  ; EDX:EAX = price * qty
    jo GB_Over                  ; OF/CF set when EDX <> 0
    jc GB_Over
    cmp eax,MAXAMT
    ja GB_Over
    mov tmpLine,eax
    add eax,runSub              ; running subtotal
    jc GB_Over
    cmp eax,MAXAMT
    ja GB_Over
    mov runSub,eax
    jmp GB_Store
GB_Over:
    mov edx,OFFSET msgOverflow
    call WriteString
    jmp GB_Qty

GB_Store:
    mov esi,itemIdx
    shl esi,2                   ; *4 (DWORD)
    mov eax,tmpId
    mov dId[esi],eax
    mov eax,tmpPrice
    mov dPrice[esi],eax
    mov eax,tmpQty
    mov dQty[esi],eax
    mov eax,tmpLine
    mov dLine[esi],eax
    inc itemIdx

    mov edx,OFFSET sItemTot
    call WriteString
    mov eax,tmpLine
    call WriteMoney
    call Crlf

    mov eax,itemIdx
    cmp eax,MAXITEMS
    jb GB_AskMore
    mov edx,OFFSET msgMaxItems
    call WriteString
    jmp GB_Done
GB_AskMore:
    mov edx,OFFSET msgMore
    call WriteString
    call ReadInt
    jo GB_Done
    cmp eax,1
    je GB_Id

GB_Cancel:
    cmp itemIdx,0
    jne GB_Done                 ; items already added -> finish the bill
    mov edx,OFFSET msgCancel
    call WriteString
    ret

GB_Done:
    mov eax,itemIdx
    mov dCount,eax
    mov draftReady,1

    call Crlf
    call CommitBill             ; tax + discount + save to smartpay.dat
    cmp draftReady,0            ; 0 = saved successfully
    jne GB_End
    mov edx,OFFSET msgOnWeb
    call WriteString
GB_End:
    ret
GenerateBill ENDP

; ==================================================================
;  MODULE 3 : TAX & DISCOUNT  (discount 10%, tax 10% after discount)
;  CommitBill runs automatically when a bill is generated (option 2) and
;  SAVES it as a PENDING transaction, so the website shows it at once.
; ==================================================================
CommitBill PROC
    call Crlf
    cmp draftReady,0
    jne TD_Go
    mov edx,OFFSET msgNoDraft
    call WriteString
    ret
TD_Go:
    mov eax,runSub              ; discount = subtotal * 10 / 100
    mov ebx,10
    mul ebx
    xor edx,edx
    mov ebx,100
    div ebx
    mov discount,eax

    mov eax,runSub              ; taxable = subtotal - discount
    sub eax,discount
    mov taxable,eax

    mov ebx,10                  ; tax = taxable * 10 / 100
    mul ebx
    xor edx,edx
    mov ebx,100
    div ebx
    mov tax,eax

    mov eax,taxable             ; final = taxable + tax
    add eax,tax
    jo TD_Over
    mov finalBill,eax

    ; ---- reduce stock for every item (keep a backup in case it fails) ----
    cld
    mov esi,OFFSET prodStock
    mov edi,OFFSET stockBak
    mov ecx,MAXPROD
    rep movsd
    mov ecx,dCount
    mov esi,0
TD_Stock:
    mov eax,dId[esi]
    call FindProduct
    jc TD_StockGone
    mov eax,dQty[esi]
    cmp eax,prodStock[ebx*4]
    ja TD_StockGone             ; website sold some in the meantime
    sub prodStock[ebx*4],eax
    add esi,4
    loop TD_Stock

    ; ---- save as a new PENDING transaction ----
    mov ebx,txCount
    mov eax,discount
    mov txDisc[ebx*4],eax
    mov eax,tax
    mov txTax[ebx*4],eax
    mov eax,finalBill
    mov txFinal[ebx*4],eax
    mov eax,runSub
    mov txSub[ebx*4],eax
    mov eax,dCount
    mov txItemCnt[ebx*4],eax
    mov txPaid[ebx*4],0
    mov txRefunded[ebx*4],0
    mov txTime[ebx*4],0
    mov txStatus[ebx],ST_PENDING

    mov eax,ebx                 ; copy the draft items into this transaction
    imul eax,MAXITEMS*4
    mov edi,eax
    mov esi,0
    mov ecx,dCount
TD_Copy:
    mov eax,dId[esi]
    mov txItemId[edi],eax
    mov eax,dPrice[esi]
    mov txItemPrice[edi],eax
    mov eax,dQty[esi]
    mov txItemQty[edi],eax
    mov eax,dLine[esi]
    mov txItemLine[edi],eax
    add esi,4
    add edi,4
    loop TD_Copy
    inc txCount

    call SaveData               ; write smartpay.dat
    jc TD_End                   ; not saved -> draft is kept, try again
    mov draftReady,0

    mov edx,OFFSET sSub
    call WriteString
    mov eax,runSub
    call WriteMoney
    call Crlf

    mov edx,OFFSET sDisc
    call WriteString
    mov eax,discount
    neg eax                     ; shown as a negative amount
    call WriteSMoney
    call Crlf

    mov edx,OFFSET sTax
    call WriteString
    mov eax,tax
    call WriteMoney
    call Crlf

    mov edx,OFFSET sFinal
    call WriteString
    mov eax,finalBill
    call WriteMoney
    call Crlf

    mov edx,OFFSET msgSaved
    call WriteString
    mov eax,txCount
    call WriteDec
    call Crlf
    ret
TD_End:
    ret
TD_StockGone:
    cld
    mov esi,OFFSET stockBak     ; put the stock back
    mov edi,OFFSET prodStock
    mov ecx,MAXPROD
    rep movsd
    mov edx,OFFSET msgStockGone
    call WriteString
    ret
TD_Over:
    mov edx,OFFSET msgOverflow
    call WriteString
    ret
CommitBill ENDP

; ------------------------------------------------------------------
; TaxDiscount (menu option 3): shows the subtotal, 10% discount, 10% tax
; and final bill of any saved transaction (recalculated from the subtotal)
; ------------------------------------------------------------------
TaxDiscount PROC
    call Crlf
    call SelectTx
    jc TX_End
    mov eax,txSub[ebx*4]        ; discount = subtotal * 10 / 100
    mov ecx,10
    mul ecx
    xor edx,edx
    mov ecx,100
    div ecx
    mov discount,eax
    mov eax,txSub[ebx*4]        ; taxable = subtotal - discount
    sub eax,discount
    mov taxable,eax
    mov ecx,10                  ; tax = taxable * 10 / 100
    mul ecx
    xor edx,edx
    mov ecx,100
    div ecx
    mov tax,eax
    mov eax,taxable             ; final = taxable + tax
    add eax,tax
    mov finalBill,eax

    mov edx,OFFSET msgRcptTx
    call WriteString
    mov eax,ebx
    inc eax
    call WriteDec
    call Crlf
    mov edx,OFFSET sSub
    call WriteString
    mov eax,txSub[ebx*4]
    call WriteMoney
    call Crlf
    mov edx,OFFSET sDisc
    call WriteString
    mov eax,discount
    neg eax
    call WriteSMoney
    call Crlf
    mov edx,OFFSET sTax
    call WriteString
    mov eax,tax
    call WriteMoney
    call Crlf
    mov edx,OFFSET sFinal
    call WriteString
    mov eax,finalBill
    call WriteMoney
    call Crlf
TX_End:
    ret
TaxDiscount ENDP

; ==================================================================
;  MODULE 4 : PAYMENT PROCESSING
;  Partial payments allowed. Shows remaining balance or change.
; ==================================================================
ProcessPayment PROC
    call Crlf
    call SelectTx
    jc PP_End
    mov selTx,ebx

    mov eax,txPaid[ebx*4]
    cmp eax,txFinal[ebx*4]
    jb PP_Due
    mov edx,OFFSET msgAlreadyPd
    call WriteString
    jmp PP_End

PP_Due:
    mov eax,txFinal[ebx*4]
    sub eax,txPaid[ebx*4]
    mov edx,OFFSET sDue
    call WriteString
    call WriteMoney
    call Crlf

    mov edx,OFFSET msgPay
    call WriteString
    call ReadInt
    jo PP_Fail
    cmp eax,0
    js PP_Fail                  ; negative
    jz PP_Fail                  ; zero
    cmp eax,MAXAMT
    ja PP_Fail                  ; above 16-bit range

    ; ---- valid amount ----
    mov ebx,selTx
    add txPaid[ebx*4],eax
    mov dl,ST_FAILED            ; clear FAILED bit: AND with NOT mask
    not dl
    mov al,txStatus[ebx]
    and al,dl
    mov txStatus[ebx],al

    mov eax,txPaid[ebx*4]
    cmp eax,txFinal[ebx*4]
    jb PP_Under

    sub eax,txFinal[ebx*4]      ; change = paid - final
    mov changeAmt,eax
    mov al,txStatus[ebx]
    or al,ST_PAID               ; set PAID
    mov dl,ST_PENDING
    not dl
    and al,dl                   ; clear PENDING
    mov txStatus[ebx],al

    call SaveData
    jc PP_End
    mov edx,OFFSET sChange
    call WriteString
    mov eax,changeAmt
    call WriteMoney
    call Crlf
    mov edx,OFFSET msgSuccess
    call WriteString
    jmp PP_End

PP_Under:
    call SaveData
    jc PP_End
    mov eax,txFinal[ebx*4]
    sub eax,txPaid[ebx*4]       ; remaining balance
    mov edx,OFFSET sRemain
    call WriteString
    call WriteMoney
    call Crlf
    mov edx,OFFSET msgInsuff
    call WriteString
    jmp PP_End

PP_Fail:
    mov ebx,selTx
    or txStatus[ebx],ST_FAILED  ; set FAILED bit
    call SaveData
    jc PP_End
    mov edx,OFFSET msgPayFailed
    call WriteString
PP_End:
    ret
ProcessPayment ENDP

; ==================================================================
;  MODULE 5 : REFUND MANAGEMENT  (signed amounts, NEG, XOR flag)
; ==================================================================
Refund PROC
    call Crlf
    call SelectTx
    jc RF_End
    mov selTx,ebx

    mov eax,txPaid[ebx*4]
    cmp eax,txFinal[ebx*4]
    jae RF_Paid
    mov edx,OFFSET msgRefNotPd
    call WriteString
    jmp RF_End

RF_Paid:
    mov eax,txFinal[ebx*4]
    sub eax,txRefunded[ebx*4]
    mov refundable,eax
    cmp eax,0
    jne RF_Ask
    mov edx,OFFSET msgRefNone
    call WriteString
    jmp RF_End

RF_Ask:
    mov edx,OFFSET sRefable
    call WriteString
    call WriteMoney
    call Crlf

    mov edx,OFFSET msgRefund
    call ReadPositive
    jc RF_End
    cmp eax,refundable
    jbe RF_Ok
    mov edx,OFFSET msgRefExceed
    call WriteString
    jmp RF_End

RF_Ok:
    mov ebx,selTx
    mov refundAmt,eax
    neg refundAmt               ; refund kept as a negative number
    add txRefunded[ebx*4],eax

    mov al,txStatus[ebx]
    or al,ST_REFUNDED           ; set REFUNDED
    mov ecx,txRefunded[ebx*4]
    cmp ecx,txFinal[ebx*4]
    jb RF_Save                  ; partial refund: keep PAID bit
    test al,ST_PAID
    jz RF_Save
    xor al,ST_PAID              ; full refund: toggle PAID off
RF_Save:
    mov txStatus[ebx],al

    mov ecx,txRefunded[ebx*4]   ; full refund -> items go back to stock
    cmp ecx,txFinal[ebx*4]
    jb RF_Print
    mov eax,ebx
    imul eax,MAXITEMS*4
    mov esi,eax
    mov ecx,txItemCnt[ebx*4]
RF_Restock:
    mov eax,txItemId[esi]
    push ebx
    call FindProduct
    jc RF_Skip
    mov eax,txItemQty[esi]
    add prodStock[ebx*4],eax
RF_Skip:
    pop ebx
    add esi,4
    loop RF_Restock
RF_Print:
    call SaveData
    jc RF_End
    mov ecx,txRefunded[ebx*4]
    cmp ecx,txFinal[ebx*4]
    jb RF_NoMsg
    mov edx,OFFSET msgRestocked
    call WriteString
RF_NoMsg:

    mov edx,OFFSET sRefDone
    call WriteString
    mov eax,refundAmt
    call WriteSMoney
    call Crlf

    mov edx,OFFSET sNet
    call WriteString
    mov eax,txFinal[ebx*4]
    sub eax,txRefunded[ebx*4]   ; adjusted balance
    call WriteMoney
    call Crlf
RF_End:
    ret
Refund ENDP

; ==================================================================
;  MODULE 6 : RECEIPT GENERATION
; ==================================================================
PrintReceipt PROC
    call Crlf
    call SelectTx
    jc PR_End
    mov selTx,ebx

    mov edx,OFFSET sLine
    call WriteString
    mov edx,OFFSET msgRcptTx
    call WriteString
    mov eax,ebx
    inc eax
    call WriteDec
    call Crlf

    mov eax,ebx                 ; ESI -> first item of this bill
    imul eax,MAXITEMS*4
    mov esi,eax
    mov ecx,txItemCnt[ebx*4]
PR_Items:
    mov edx,OFFSET sItemID
    call WriteString
    mov eax,txItemId[esi]
    call WriteDec
    mov edx,OFFSET sColon
    call WriteString
    mov eax,txItemPrice[esi]
    call WriteMoney
    mov edx,OFFSET sTimes
    call WriteString
    mov eax,txItemQty[esi]
    call WriteDec
    mov edx,OFFSET sEquals
    call WriteString
    mov eax,txItemLine[esi]
    call WriteMoney
    call Crlf
    add esi,4
    loop PR_Items

    mov edx,OFFSET sLine
    call WriteString

    mov edx,OFFSET sSub
    call WriteString
    mov eax,txSub[ebx*4]
    call WriteMoney
    call Crlf

    mov edx,OFFSET sDisc
    call WriteString
    mov eax,txDisc[ebx*4]
    neg eax
    call WriteSMoney
    call Crlf

    mov edx,OFFSET sTax
    call WriteString
    mov eax,txTax[ebx*4]
    call WriteMoney
    call Crlf

    mov edx,OFFSET sFinal
    call WriteString
    mov eax,txFinal[ebx*4]
    call WriteMoney
    call Crlf

    mov edx,OFFSET sPaid
    call WriteString
    mov eax,txPaid[ebx*4]
    call WriteMoney
    call Crlf

    mov eax,txPaid[ebx*4]
    cmp eax,txFinal[ebx*4]
    jb PR_Remain
    sub eax,txFinal[ebx*4]
    mov edx,OFFSET sChange
    call WriteString
    call WriteMoney
    call Crlf
    jmp PR_Refund
PR_Remain:
    mov eax,txFinal[ebx*4]
    sub eax,txPaid[ebx*4]
    mov edx,OFFSET sRemain
    call WriteString
    call WriteMoney
    call Crlf

PR_Refund:
    mov eax,txRefunded[ebx*4]
    cmp eax,0
    je PR_Status
    mov edx,OFFSET sRefTotal
    call WriteString
    mov eax,txRefunded[ebx*4]
    neg eax
    call WriteSMoney
    call Crlf
    mov edx,OFFSET sNet
    call WriteString
    mov eax,txFinal[ebx*4]
    sub eax,txRefunded[ebx*4]
    call WriteMoney
    call Crlf

PR_Status:
    mov edx,OFFSET sStatus
    call WriteString
    call ShowStatus
    call Crlf
    call Crlf
    call GetStatusCode
    mov edx,bannerTbl[eax*4]
    call WriteString
PR_End:
    ret
PrintReceipt ENDP

; ==================================================================
;  MODULE 7 : TRANSACTION HISTORY
; ==================================================================
ShowHistory PROC
    call Crlf
    mov ecx,txCount
    cmp ecx,0
    je SH_Empty

    mov edx,OFFSET histHead
    call WriteString
    mov ebx,0
SH_Loop:
    mov eax,ebx
    inc eax
    call WriteDec
    mov edx,OFFSET sTab
    call WriteString
    mov eax,txFinal[ebx*4]
    call WriteMoney
    mov edx,OFFSET sTab
    call WriteString
    mov eax,txPaid[ebx*4]
    call WriteMoney
    mov edx,OFFSET sTab
    call WriteString
    call ShowStatus
    mov edx,OFFSET sTab
    call WriteString
    mov edx,OFFSET sTab
    call WriteString
    push ebx
    movzx eax,txStatus[ebx]
    mov ebx,TYPE BYTE
    call WriteBinB              ; status flag byte in binary
    pop ebx
    call Crlf
    inc ebx
    loop SH_Loop
    ret
SH_Empty:
    mov edx,OFFSET msgHistEmpty
    call WriteString
    ret
ShowHistory ENDP

; ==================================================================
;  MAIN MENU
; ==================================================================
main PROC
Menu:
    mov edx,OFFSET titleMsg
    call WriteString
    mov edx,OFFSET menuMsg
    call WriteString
    call ReadInt
    jo BadChoice
    mov choice,eax
    call LoadData               ; pick up anything the website changed

    cmp choice,1
    je Option1
    cmp choice,2
    je Option2
    cmp choice,3
    je Option3
    cmp choice,4
    je Option4
    cmp choice,5
    je Option5
    cmp choice,6
    je Option6
    cmp choice,7
    je Option7
    cmp choice,8
    je ExitProgram

BadChoice:
    mov edx,OFFSET msgBadChoice
    call WriteString
    jmp Menu

Option1:
    call ManageProducts
    jmp Menu
Option2:
    call GenerateBill
    jmp Menu
Option3:
    call TaxDiscount
    jmp Menu
Option4:
    call ProcessPayment
    jmp Menu
Option5:
    call Refund
    jmp Menu
Option6:
    call PrintReceipt
    jmp Menu
Option7:
    call ShowHistory
    jmp Menu

ExitProgram:
    call Crlf
    mov edx,OFFSET msgBye
    call WriteString
    exit
main ENDP

END main
