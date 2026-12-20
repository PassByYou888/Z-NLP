program _527_NLP_FingerDesk;

{
  NLP demo 527 - fingerprint desk.  Lazarus/FPC port of the Delphi VCL project
  S:\NLP_Demo\_527_NLP_FingerDesk.

  Twenty reviews (six products, three phrasings each, plus two singletons) become
  64-bit simhash fingerprints over character bigrams.  The desk reports the
  hamming distance to the group head, the nearest review outside the group, and
  re-clusters live while the threshold slider moves.

  Command line:
    --selftest        fingerprint, cluster, check, capture, exit
    --clicks          press every button, toggle the filter, capture
    --shot=<file>     compute and capture to <file>
    --resize          compute, shrink to 980x620, capture
}

{$MODE DELPHI}{$H+}{$codepage utf8}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _527_FingerForm,
  NLPDemo.Kit;

var
  AppForm: TFingerForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 527 FingerDesk';

  EvidenceBegin;
  InstallCrashLog;
  try
    Application.CreateForm(TFingerForm, AppForm);
    AppForm.SetupDemo;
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
