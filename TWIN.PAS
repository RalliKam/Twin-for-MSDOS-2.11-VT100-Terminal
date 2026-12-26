program TWIN;
{
  TWIN DOS 2.1 - Two-panel file manager
  Copyright (c) 2026 Ralf Kammel
  SPDX-License-Identifier: GPL-3.0-or-later
  See LICENSE for the full license text.

  Turbo Pascal for V20-MBC, MS-DOS 2.11, VT100 terminal.
}
const
  MaxFiles = 240;
  Visible = 18;
  BufSize = 4096;
  Esc = #27;
  Normal = 1;
  SelectedAttr = 2;
  HeaderAttr = 3;
  ActiveAttr = 4;
  InactiveAttr = 5;
  StatusAttr = 6;
  CommandAttr = 7;
  PathActive = 8;
type
  NameStr = string[12];
  PathStr = string[80];
  LineStr = string[80];
  RowStr = string[38];
  RegPack = record
    AX,BX,CX,DX,BP,SI,DI,DS,ES,Flags: Integer
  end;
  DTARec = packed record
    Reserved: array[0..20] of Byte;
    Attr: Byte;
    Time, Date: Integer;
    Size: array[0..3] of Byte;
    Name: array[0..12] of Char
  end;
var
  Names: array[1..2,1..MaxFiles] of NameStr;
  Sizes: array[1..2,1..MaxFiles] of Integer;
  Dates: array[1..2,1..MaxFiles] of Integer;
  Attrs: array[1..2,1..MaxFiles] of Byte;
  Paths: array[1..2] of PathStr;
  Counts, Sel, Top: array[1..2] of Integer;
  Shown: array[1..2,1..Visible] of RowStr;
  ShownAttr: array[1..2,1..Visible] of Integer;
  RowCache: array[1..2,1..MaxFiles] of RowStr;
  CacheReady: array[1..2] of Boolean;
  VideoBuf: array[0..4095] of Char;
  VideoLen, VideoAttr: Integer;
  Cut: array[1..2] of Boolean;
  Active: Integer;
  DTA: DTARec;
  Regs: RegPack;
  SavedDTA: record Ofs, Segm: Integer end;
  K, ExtKey: Char;
  Done: Boolean;

procedure ClearRegs;
begin
  FillChar(Regs,SizeOf(Regs),0)
end;

procedure SetDTA;
begin
  ClearRegs;
  Regs.AX := $1A00;
  Regs.DS := Seg(DTA);
  Regs.DX := Ofs(DTA);
  MsDos(Regs)
end;

{ DOS handle output keeps all screen traffic on the console. }
procedure OutText(S: LineStr);
var R: RegPack; N: Integer;
begin
  if Length(S) <> 0 then
  begin
    FillChar(R,SizeOf(R),0);
    R.AX := $4000;
    R.BX := 1;
    R.CX := Length(S);
    R.DS := Seg(S);
    R.DX := Ofs(S) + 1;
    MsDos(R)
  end
end;

procedure Cursor(X,Y: Integer);
var A,B: string[3];
begin
  Str(Y:1,A);
  Str(X:1,B);
  OutText(#27 + '[' + A + ';' + B + 'H')
end;

procedure SetAttr(A: Integer);
begin
  case A of
    Normal: OutText(#27 + '[0;37;44m');
    SelectedAttr: OutText(#27 + '[0;30;46m');
    HeaderAttr: OutText(#27 + '[0;1;33;44m');
    ActiveAttr: OutText(#27 + '[0;1;37;42m');
    InactiveAttr: OutText(#27 + '[0;37;44m');
    StatusAttr: OutText(#27 + '[0;37;40m');
    CommandAttr: OutText(#27 + '[0;1;30;47m')
    ;
    PathActive: OutText(#27 + '[0;1;37;42m')
  else OutText(#27 + '[0m')
  end
end;

procedure ClearScreen;
begin
  OutText(#27 + '[2J' + #27 + '[H')
end;

procedure AtText(X,Y,Attr: Integer; S: LineStr);
begin
  SetAttr(Attr);
  Cursor(X,Y);
  OutText(S)
end;

{ DEC special graphics: l k m j are corners, q horizontal, x vertical. }
procedure Frame(X,Y,A: Integer; S: LineStr);
begin
  SetAttr(A);
  Cursor(X,Y);
  OutText(#27 + '(0' + S + #27 + '(B')
end;

procedure DrawRow(X,Y,A: Integer; S: LineStr);
begin
  S[17] := #179;
  S[28] := #179;
  AtText(X,Y,A,S)
end;

function Spaces(N: Integer): LineStr;
begin
  Spaces := Copy('                                        ' +
                 '                                        ',1,N)
end;

function Upper(S: PathStr): PathStr;
var I: Integer;
begin
  for I := 1 to Length(S) do S[I] := UpCase(S[I]);
  Upper := S
end;

function Join(P: Integer; N: NameStr): PathStr;
begin
  if Paths[P][Length(Paths[P])] = '\' then
    Join := Paths[P] + N
  else Join := Paths[P] + '\' + N
end;

function SizeKB: Integer;
var B: Real;
begin
  B := DTA.Size[3]*16777216.0 + DTA.Size[2]*65536.0 +
       DTA.Size[1]*256.0 + DTA.Size[0];
  if B > 33553408.0 then SizeKB := -1
  else SizeKB := Trunc((B + 1023.0) / 1024.0)
end;

function FileAttr(P: Integer; N: NameStr; Fallback: Byte): Byte;
var S: string[80]; R: RegPack;
begin
  S := Join(P,N) + #0;
  FillChar(R,SizeOf(R),0);
  R.AX := $4300;
  R.DS := Seg(S);
  R.DX := Ofs(S) + 1;
  MsDos(R);
  if (R.Flags and 1) = 0 then FileAttr := R.CX and $FF
  else FileAttr := Fallback
end;

function ComesBefore(P,A,B: Integer): Boolean;
var DA,DB: Boolean;
begin
  DA := (Attrs[P,A] and $10) <> 0;
  DB := (Attrs[P,B] and $10) <> 0;
  if DA <> DB then ComesBefore := DA
  else ComesBefore := Names[P,A] < Names[P,B]
end;

procedure SortDir(P: Integer);
var First,Gap,I,J,K,V: Integer; N: NameStr; A: Byte;
begin
  First := 1;
  if Counts[P] > 0 then
    if Names[P,1] = '..' then First := 2;
  Gap := (Counts[P] - First + 1) div 2;
  while Gap > 0 do
  begin
    for I := First + Gap to Counts[P] do
    begin
      J := I;
      while J >= First + Gap do
      begin
        K := J - Gap;
        if not ComesBefore(P,J,K) then J := First
        else
        begin
          N := Names[P,J];
          Names[P,J] := Names[P,K];
          Names[P,K] := N;
          V := Sizes[P,J];
          Sizes[P,J] := Sizes[P,K];
          Sizes[P,K] := V;
          V := Dates[P,J];
          Dates[P,J] := Dates[P,K];
          Dates[P,K] := V;
          A := Attrs[P,J];
          Attrs[P,J] := Attrs[P,K];
          Attrs[P,K] := A;
          J := K
        end
      end
    end;
    Gap := Gap div 2
  end
end;

procedure Status(S: LineStr);
begin
  AtText(1,23,StatusAttr,S + Spaces(80-Length(S)))
end;

procedure LoadDir(P: Integer);
var Mask: PathStr; Z: string[80]; N: NameStr; I: Integer;
begin
  Status('read directory');
  CacheReady[P] := False;
  Counts[P] := 0;
  Cut[P] := False;
  { Reserve the first entry for the parent outside the drive root. }
  if Length(Paths[P]) > 3 then
  begin
    Counts[P] := 1;
    Names[P,1] := '..';
    Sizes[P,1] := 0;
    Dates[P,1] := 0;
    Attrs[P,1] := $10
  end;
  Mask := Paths[P];
  if Mask[Length(Mask)] <> '\' then Mask := Mask + '\';
  Z := Mask + '????????.???' + #0;
  SetDTA;
  ClearRegs;
  Regs.AX := $4E00;
  Regs.CX := $16;
  Regs.DS := Seg(Z);
  Regs.DX := Ofs(Z) + 1;
  MsDos(Regs);
  while (Regs.Flags and 1) = 0 do
  begin
    N := '';
    I := 0;
    while (I < 12) and (DTA.Name[I] <> #0) do
    begin
      N := N + DTA.Name[I];
      I := I + 1
    end;
    if (N <> '') and (N <> '.') and (N <> '..') then
    begin
      if Counts[P] < MaxFiles then
      begin
        Counts[P] := Counts[P] + 1;
        Names[P,Counts[P]] := N;
        Sizes[P,Counts[P]] := SizeKB;
        Dates[P,Counts[P]] := DTA.Date;
        Attrs[P,Counts[P]] := FileAttr(P,N,DTA.Attr)
      end
      else Cut[P] := True
    end;
    ClearRegs;
    Regs.AX := $4F00;
    MsDos(Regs)
  end;
  SortDir(P);
  if Counts[P] = 0 then Sel[P] := 0
  else if Sel[P] < 1 then Sel[P] := 1
  else if Sel[P] > Counts[P] then Sel[P] := Counts[P];
  Top[P] := 1;
  Status('')
end;

procedure CopyPanelData(Source,Dest: Integer);
var I: Integer;
begin
  Paths[Dest] := Paths[Source];
  Counts[Dest] := Counts[Source];
  Cut[Dest] := Cut[Source];
  for I := 1 to Counts[Source] do
  begin
    Names[Dest,I] := Names[Source,I];
    Sizes[Dest,I] := Sizes[Source,I];
    Dates[Dest,I] := Dates[Source,I];
    Attrs[Dest,I] := Attrs[Source,I]
  end;
  Sel[Dest] := 1;
  Top[Dest] := 1;
  CacheReady[Dest] := False
end;

procedure VisibleSel(P: Integer);
begin
  if Sel[P] < Top[P] then Top[P] := Sel[P];
  if Sel[P] >= Top[P] + Visible then Top[P] := Sel[P] - Visible + 1;
  if Top[P] < 1 then Top[P] := 1
end;

function TwoDigits(N: Integer): LineStr;
begin
  TwoDigits := Chr(48 + N div 10) + Chr(48 + N mod 10)
end;

function DateText(D: Integer): LineStr;
var Y,M,Day: Integer;
begin
  if D = 0 then DateText := ''
  else
  begin
    Y := ((D shr 9) and 127) + 1980;
    M := (D shr 5) and 15;
    Day := D and 31;
    DateText := TwoDigits(Day) + '-' + TwoDigits(M) + '-' +
                TwoDigits(Y mod 100)
  end
end;

function RowText(P,N: Integer): LineStr;
var S,T: LineStr; I: Integer;
begin
  S := Spaces(38);
  S[17] := '|';
  S[28] := '|';
  if (N >= 1) and (N <= Counts[P]) then
  begin
    T := Names[P,N];
    if (Attrs[P,N] and $10) <> 0 then
      if T <> '..' then T := '[' + T + ']';
    for I := 1 to Length(T) do S[I] := T[I];
    if Names[P,N] <> '..' then
    begin
      T := DateText(Dates[P,N]);
      for I := 1 to Length(T) do S[18+I] := T[I]
    end;
    if Names[P,N] = '..' then T := ''
    else if (Attrs[P,N] and $10) <> 0 then T := '<DIR>'
    else if Sizes[P,N] < 0 then T := '>32767KB'
    else
    begin
      Str(Sizes[P,N]:5,T);
      T := T + ' KB'
    end;
    for I := 1 to Length(T) do S[38-Length(T)+I] := T[I]
  end;
  RowText := S
end;

procedure CommandBar;
var S: LineStr;
begin
  S := 'Up/Dn Sel | Lt/Rt Panel | C Copy | D Del | R Ren | S Show | ' +
       'L Log Drive | Q Quit';
  AtText(1,24,CommandAttr,S + Spaces(80-Length(S)))
end;

procedure FlushVideo;
var R: RegPack;
begin
  if VideoLen = 0 then Exit;
  FillChar(R,SizeOf(R),0);
  R.AX := $4000;
  R.BX := 1;
  R.CX := VideoLen;
  R.DS := Seg(VideoBuf);
  R.DX := Ofs(VideoBuf);
  MsDos(R);
  VideoLen := 0
end;

procedure VideoChar(C: Char);
begin
  if VideoLen = SizeOf(VideoBuf) then FlushVideo;
  VideoBuf[VideoLen] := C;
  VideoLen := VideoLen + 1
end;

procedure VideoText(S: LineStr);
var I: Integer;
begin
  for I := 1 to Length(S) do VideoChar(S[I])
end;

procedure VideoNumber(N: Integer);
begin
  if N >= 10 then VideoChar(Chr(48 + N div 10));
  VideoChar(Chr(48 + N mod 10))
end;

procedure VideoPosition(X,Y: Integer);
begin
  VideoText(#27 + '[');
  VideoNumber(Y);
  VideoChar(';');
  VideoNumber(X);
  VideoChar('H')
end;

procedure UpdateList(P: Integer);
var X,Y,N,A,F,L,I: Integer; S,T: RowStr;
begin
  X := (P-1)*40 + 2;
  if not CacheReady[P] then
  begin
    for N := 1 to Counts[P] do
    begin
      S := RowText(P,N);
      S[17] := #179;
      S[28] := #179;
      RowCache[P,N] := S
    end;
    CacheReady[P] := True
  end;
  VideoLen := 0;
  VideoAttr := -1;
  for Y := 1 to Visible do
  begin
    N := Top[P] + Y - 1;
    A := Normal;
    if (P = Active) and (N = Sel[P]) and (N <= Counts[P]) then
      A := SelectedAttr;
    if (N >= 1) and (N <= Counts[P]) then S := RowCache[P,N]
    else S := '                             ' +
              '         ';
    S[17] := #179;
    S[28] := #179;
    if (Shown[P,Y] <> S) or (ShownAttr[P,Y] <> A) then
    begin
      if ShownAttr[P,Y] <> A then
      begin F := 1; L := 38 end
      else
      begin
        T := Shown[P,Y];
        F := 39;
        L := 0;
        for I := 1 to 38 do
          if T[I] <> S[I] then
          begin
            if F = 39 then F := I;
            L := I
          end;
      end;
      if F <= L then
      begin
        if VideoAttr <> A then
        begin
          if A = SelectedAttr then VideoText(#27 + '[0;30;46m')
          else VideoText(#27 + '[0;37;44m');
          VideoAttr := A
        end;
        VideoPosition(X+F-1,Y+3);
        for I := F to L do VideoChar(S[I])
      end;
      Shown[P,Y] := S;
      ShownAttr[P,Y] := A
    end
  end;
  FlushVideo
end;

procedure DrawPanel(P: Integer);
var X,Y,N,A: Integer; S: LineStr;
begin
  X := (P-1)*40 + 1;
  S := ''; 
  for Y := 1 to 38 do S := S + #205;
  A := InactiveAttr;
  AtText(X,1,A,#201 + S + #187);
  if P = 1 then AtText(X+3,1,A,' TWIN-V20-MBC-DOS 2.11-VT100 ')
  else AtText(X+3,1,A,' (c) Ralf Kammel 2026 V 2.1 ');
  for Y := 2 to 21 do
  begin
    AtText(X,Y,Normal,#186);
    AtText(X+39,Y,Normal,#186)
  end;
  AtText(X,22,Normal,#200 + S + #188);
  if P = Active then A := ActiveAttr else A := InactiveAttr;
  S := Paths[P];
  if Length(S) > 36 then S := '...' + Copy(S,Length(S)-32,33);
  if P = Active then S := '>' + S else S := ' ' + S;
  AtText(X+1,2,A,S + Spaces(38-Length(S)));
  DrawRow(X+1,3,HeaderAttr,
    'Name            | Date     | Size     ');
  UpdateList(P)
end;

procedure Screen;
var P,Y: Integer;
begin
  SetAttr(Normal);
  ClearScreen;
  for P := 1 to 2 do
    for Y := 1 to Visible do ShownAttr[P,Y] := -1;
  DrawPanel(1);
  DrawPanel(2);
  Status('Arrow keys select files and switch panels');
  CommandBar
end;

procedure UpdatePanelHead(P: Integer);
var X,A: Integer; S: LineStr;
begin
  X := (P-1)*40 + 1;
  if P = Active then A := ActiveAttr else A := InactiveAttr;
  S := Paths[P];
  if Length(S) > 36 then S := '...' + Copy(S,Length(S)-32,33);
  if P = Active then S := '>' + S else S := ' ' + S;
  AtText(X+1,2,A,S + Spaces(38-Length(S)));
  UpdateList(P)
end;

procedure MoveSel(D: Integer);
var P,OldSel: Integer;
begin
  P := Active;
  if Counts[P] > 0 then
  begin
    OldSel := Sel[P];
    Sel[P] := Sel[P] + D;
    if Sel[P] < 1 then Sel[P] := 1;
    if Sel[P] > Counts[P] then Sel[P] := Counts[P];
    if OldSel <> Sel[P] then
    begin
      VisibleSel(P);
      UpdateList(P)
    end
  end
end;

function ParentPath(S: PathStr): PathStr;
var I: Integer;
begin
  I := Length(S);
  while (I > 3) and (S[I] <> '\') do I := I - 1;
  if I > 3 then I := I - 1;
  ParentPath := Copy(S,1,I)
end;

procedure OpenDir;
label 99;
var P: Integer; S: PathStr;
begin
  P := Active;
  if Counts[P] = 0 then goto 99;
  if (Attrs[P,Sel[P]] and $10) <> 0 then
  begin
    if Names[P,Sel[P]] = '..' then S := ParentPath(Paths[P])
    else S := Join(P,Names[P,Sel[P]]);
    if Length(S) <= 61 then
    begin
      Paths[P] := S;
      Sel[P] := 1;
      LoadDir(P);
      UpdatePanelHead(P)
    end
  end
  ;
99: begin end
end;

procedure GoParent;
var P: Integer;
begin
  P := Active;
  Paths[P] := ParentPath(Paths[P]);
  Sel[P] := 1;
  LoadDir(P);
  UpdatePanelHead(P)
end;

function ReadChar: Char;
begin
  ClearRegs;
  Regs.AX := $0800;
  MsDos(Regs);
  ReadChar := Chr(Regs.AX and 255)
end;

procedure ReadLine(var S: PathStr);
var C: Char; T: LineStr;
begin
  S := '';
  C := ReadChar;
  while C <> #13 do
  begin
    if C = #8 then
    begin
      if Length(S) > 0 then
      begin
        S := Copy(S,1,Length(S)-1);
        OutText(#8 + ' ' + #8)
      end
    end
    else if (C >= ' ') and (C <= '~') and (Length(S) < 60) then
    begin
      S := S + C;
      T := C;
      OutText(T)
    end;
    C := ReadChar
  end
end;

procedure ChangePath;
var S: PathStr; P,E: Integer;
begin
  P := Active;
  Status('Path (e.g. C:\DATA, empty cancels)');
  SetAttr(StatusAttr);
  Cursor(1,23);
  OutText(Spaces(60));
  Cursor(1,23);
  ReadLine(S);
  if S <> '' then
  begin
    S := Upper(S);
    {$I-}
    ChDir(S);
    E := IOResult;
    {$I+}
    if E = 0 then
    begin
      GetDir(0,S);
      Paths[P] := S;
      Sel[P] := 1;
      LoadDir(P);
      UpdatePanelHead(P)
    end
    else Status('Directory not found.')
  end;
  CommandBar
end;

procedure CopyFile;
label 99;
var P,Q,E,N: Integer; Src,Dst: PathStr;
    F,G: file; Buf: array[0..4095] of Byte;
    Ch: Char; Exists,Good: Boolean;
begin
  P := Active;
  Q := 3-P;
  if Counts[P] = 0 then goto 99;
  N := Sel[P];
  if (Attrs[P,N] and $10) <> 0 then
  begin Status('Select a file.'); goto 99 end;
  Src := Join(P,Names[P,N]);
  Dst := Join(Q,Names[P,N]);
  if Upper(Src) = Upper(Dst) then
  begin Status('Source and destination are identical.'); goto 99 end;
  Assign(F,Src);
  Assign(G,Dst);
  {$I-}
  Reset(F,1);
  E := IOResult;
  {$I+}
  if E <> 0 then begin Status('Cannot open source.'); goto 99 end;
  {$I-}
  Reset(G,1);
  Exists := IOResult = 0;
  if Exists then Close(G);
  E := IOResult;
  {$I+}
  if Exists then
  begin
    Status('Destination exists. Overwrite (Y/N)?');
    Ch := ReadChar;
    if UpCase(Ch) <> 'Y' then
    begin
      {$I-} Close(F); E := IOResult; {$I+}
      Status('Copy cancelled.');
      goto 99
    end
  end;
  Status('Copying ' + Src + ' -> ' + Dst);
  {$I-}
  Rewrite(G,1);
  E := IOResult;
  {$I+}
  if E <> 0 then
  begin
    {$I-} Close(F); E := IOResult; {$I+}
    Status('Cannot create destination.');
    goto 99
  end;
  Good := True;
  repeat
    {$I-}
    BlockRead(F,Buf,SizeOf(Buf),N);
    E := IOResult;
    {$I+}
    if E <> 0 then Good := False
    else if N > 0 then
    begin
      {$I-}
      BlockWrite(G,Buf,N,E);
      Good := IOResult = 0;
      {$I+}
      if E <> N then Good := False
    end
  until (N < SizeOf(Buf)) or not Good;
  {$I-}
  Close(F);
  E := IOResult;
  if E <> 0 then Good := False;
  Close(G);
  E := IOResult;
  if E <> 0 then Good := False;
  {$I+}
  LoadDir(Q);
  UpdatePanelHead(Q);
  if Good then Status('File copied.') else Status('Copy failed.')
  ;
99: begin end
end;

procedure DeleteFile;
label 99;
var P,N,E: Integer; S: PathStr; F: file; C: Char;
begin
  P := Active;
  if Counts[P] = 0 then goto 99;
  N := Sel[P];
  if (Attrs[P,N] and $10) <> 0 then
  begin Status('Select a file.'); goto 99 end;
  S := Join(P,Names[P,N]);
  Status('Delete ' + Names[P,N] + ' (Y/N)?');
  C := ReadChar;
  if UpCase(C) <> 'Y' then begin Status('Delete cancelled.'); goto 99 end;
  Assign(F,S);
  {$I-} Erase(F); E := IOResult; {$I+}
  if E = 0 then begin LoadDir(P); UpdatePanelHead(P); Status('File deleted.') end
  else Status('Delete failed.')
  ;
99: begin end
end;

procedure RenameFile;
label 99;
var P,N,E: Integer; S,T: PathStr; NewName: NameStr; F: file;
begin
  P := Active;
  if Counts[P] = 0 then goto 99;
  N := Sel[P];
  if (Attrs[P,N] and $10) <> 0 then
  begin Status('Select a file.'); goto 99 end;
  Status('New name (8.3, empty cancels):');
  SetAttr(StatusAttr);
  Cursor(1,23);
  OutText(Spaces(60));
  Cursor(1,23);
  ReadLine(S);
  NewName := S;
  NewName := Upper(NewName);
  if NewName = '' then begin Status('Rename cancelled.'); goto 99 end;
  if (Pos('\',NewName) <> 0) or (Pos(':',NewName) <> 0) or
     (Pos('*',NewName) <> 0) or (Pos('?',NewName) <> 0) then
  begin Status('Invalid file name.'); goto 99 end;
  S := Join(P,Names[P,N]);
  T := Join(P,NewName);
  Assign(F,S);
  {$I-} Rename(F,T); E := IOResult; {$I+}
  if E = 0 then begin LoadDir(P); UpdatePanelHead(P); Status('File renamed.') end
  else Status('Rename failed.')
  ;
99: begin end
end;

procedure ShowFile;
label 99;
var P,E,N,I,R: Integer; F: file;
    B: array[0..127] of Byte; S: PathStr; Ch: Char;
    LineBuf: LineStr; Stop,WasCR: Boolean;

  procedure EmitLine;
  begin
    if R > 22 then
    begin
      Status('Any key: next page   Q: quit');
      Ch := ReadChar;
      if UpCase(Ch) = 'Q' then Stop := True
      else begin SetAttr(Normal); ClearScreen; R := 2 end
    end;
    if not Stop then
    begin
      if Length(LineBuf) > 0 then
      begin Cursor(1,R); OutText(LineBuf) end;
      R := R + 1;
      LineBuf := ''
    end
  end;

  procedure AddChar(C: Char);
  begin
    if Length(LineBuf) = 80 then EmitLine;
    if not Stop then LineBuf := LineBuf + C
  end;

begin
  P := Active;
  if Counts[P] = 0 then goto 99;
  if (Attrs[P,Sel[P]] and $10) <> 0 then goto 99;
  S := Join(P,Names[P,Sel[P]]);
  Assign(F,S);
  {$I-} Reset(F,1); E := IOResult; {$I+}
  if E <> 0 then begin Status('Cannot open file.'); goto 99 end;
  SetAttr(Normal);
  ClearScreen;
  AtText(1,1,HeaderAttr,'File: ' + Names[P,Sel[P]]);
  SetAttr(Normal);
  R := 2; LineBuf := ''; Stop := False; WasCR := False;
  repeat
    {$I-} BlockRead(F,B,128,N); E := IOResult; {$I+}
    if E <> 0 then Stop := True;
    I := 0;
    while (I < N) and not Stop do
    begin
      if B[I] = 26 then Stop := True
      else if B[I] = 13 then
      begin EmitLine; WasCR := True end
      else if B[I] = 10 then
      begin
        if not WasCR then EmitLine;
        WasCR := False
      end
      else
      begin
        WasCR := False;
        if B[I] = 9 then
        begin
          repeat AddChar(' ')
          until Stop or ((Length(LineBuf) mod 8) = 0)
        end
        else
        begin
          if (B[I] >= 32) and (B[I] < 127) then Ch := Chr(B[I])
          else Ch := '.';
          AddChar(Ch)
        end
      end;
      I := I + 1
    end
  until (N = 0) or Stop;
  if (E = 0) and (Length(LineBuf) > 0) then EmitLine;
  {$I-} Close(F); E := IOResult; {$I+}
  if not Stop then begin Status('End of file. Press any key.'); Ch := ReadChar end;
  Screen;
  Status('View finished.')
  ;
99: begin end
end;
procedure Help;
var Ch: Char;
begin
  SetAttr(Normal); ClearScreen;
  AtText(1,1,HeaderAttr,'TWIN DOS - Help');
  SetAttr(Normal);
  AtText(1,3,Normal,'Arrows     Select files and switch panels');
  AtText(1,4,Normal,'Enter      Open directory');
  AtText(1,5,Normal,'Backspace  Parent directory');
  AtText(1,6,Normal,'C          Copy file to other panel');
  AtText(1,7,Normal,'D          Delete file');
  AtText(1,8,Normal,'R          Rename file');
  AtText(1,9,Normal,'S          Show text file');
  AtText(1,10,Normal,'L          Log drive or directory path');
  AtText(1,11,Normal,'H          Help');
  AtText(1,12,Normal,'Q          Quit');
  Status('Press any key to return.');
  Ch := ReadChar;
  Screen
end;

procedure ReadKey;
begin
  K := ReadChar;
  if K = #27 then
  begin
    ExtKey := ReadChar;
    if (ExtKey = '[') or (ExtKey = 'O') then ExtKey := ReadChar;
    case ExtKey of
      'A': ExtKey := #72;
      'B': ExtKey := #80;
      'C': ExtKey := #77;
      'D': ExtKey := #75
    end;
    K := #0
  end
  else if K = #0 then begin ExtKey := ReadChar; K := #0 end
end;

var P,E: Integer; StartPath: PathStr;
begin
  ClearRegs;
  Regs.AX := $2F00;
  MsDos(Regs);
  SavedDTA.Ofs := Regs.BX;
  SavedDTA.Segm := Regs.ES;
  ClearRegs;
  Regs.AX := $3000;
  MsDos(Regs);
  if (Regs.AX and $FF) < 2 then
  begin WriteLn('DOS 2.0 or later required.'); Halt end;
  Active := 1;
  StartPath := 'A:\';
  SetAttr(Normal);
  ClearScreen;
  for P := 1 to 2 do
  begin
    Paths[P] := StartPath;
    Sel[P] := 1;
    Counts[P] := 0;
    Top[P] := 1
  end;
  Screen;
  LoadDir(1);
  CopyPanelData(1,2);
  UpdateList(1);
  UpdateList(2);
  Done := False;
  repeat
    ReadKey;
    if K = #0 then
      case ExtKey of
        #72: MoveSel(-1);
        #80: MoveSel(1);
        #75,#77:
          begin
            Active := 3-Active;
            UpdatePanelHead(1);
            UpdatePanelHead(2)
          end
      end
    else
      case UpCase(K) of
        #13: OpenDir;
        #8: GoParent;
        'L': ChangePath;
        'C': CopyFile;
        'D': DeleteFile;
        'R': RenameFile;
        'S': ShowFile;
        'H': Help;
        'Q': Done := True
      end
  until Done;
  ClearRegs;
  Regs.AX := $1A00;
  Regs.DS := SavedDTA.Segm;
  Regs.DX := SavedDTA.Ofs;
  MsDos(Regs);
  OutText(#27 + '[0m');
  ClearScreen
end.
