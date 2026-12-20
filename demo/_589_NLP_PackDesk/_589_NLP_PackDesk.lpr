program _589_NLP_PackDesk;

{$mode objfpc}{$H+}

{
  _589_NLP_PackDesk - 数据打包自检台.  Lazarus/FPC port of the Delphi VCL project
  S:\NLP_Demo\_589_NLP_PackDesk (_589_DeskForm.pas + .dfm, model, engine).

  The claim: the program folder holds no data directory and six tables still load.  The
  tables travel in one zlib pack written next to the exe, with a header that records rows,
  raw bytes, packed bytes and two CRCs per table.  The desk reads the pack back, unpacks
  every block, checks both CRCs, and only then runs one sentence through the unpacked
  tables.

  The pack is written by hand in _589_PackEngine.pas because Z.NLP.DataPack cannot be used
  under FPC 3.2.2 (porting KB, defect 58), and because a hand written format makes every
  number on the page measurable.

  All paths are relative to the executable: inputs are read from, and outputs written to,
  the folder the .exe lives in, with the .exe name as prefix.
}
uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _589_PackEngine,
  _589_PackDesk,
  NLPDemo.Kit;

var
  AppForm: TPackDeskForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 589 数据打包自检台';

  EvidenceBegin;
  InstallCrashLog;
  try
    Application.CreateForm(TPackDeskForm, AppForm);
    // --selftest / --clicks / --resize=WxH / --shot=file write their artefacts and close
    AppForm.Run_Mode;
    Application.Run;
  except
    on E: Exception do
      begin
        EvidenceNote('EXCEPTION ' + E.ClassName + ': ' + E.Message);
        SaveUtf8Text(ExeSideFile('error.log'),
          'EXCEPTION ' + E.ClassName + sLineBreak + E.Message + sLineBreak);
        Application.Terminate;
      end;
  end;
  EvidenceFinish;
end.
