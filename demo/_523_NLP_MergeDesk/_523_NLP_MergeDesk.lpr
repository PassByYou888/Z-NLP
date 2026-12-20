program _523_NLP_MergeDesk;

{
  NLP demo 523 - merge desk for near-duplicate feedback.  Lazarus/FPC port of the
  Delphi VCL project S:\NLP_Demo\_523_NLP_MergeDesk.

  Eighteen product page comments: six themes, three phrasings each.  Every sentence
  is embedded with a TF-IDF fitted on those eighteen sentences only; a sentence then
  joins the first cluster whose leader is at least as close as the slider says,
  otherwise it starts a new cluster.  The member pane lists each sentence of the
  chosen group with its similarity to the leader.

  Command line:
    --selftest        merge, check, capture the window, exit
    --clicks          merge, move the gate, press every button, capture
    --shot=<file>     merge and capture to <file>
    --resize          merge, shrink to 980x620, capture
}

{$MODE DELPHI}{$H+}{$codepage utf8}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _523_MergeForm,
  NLPDemo.Kit;

var
  AppForm: TMergeForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 523 MergeDesk';

  EvidenceBegin;
  InstallCrashLog;
  try
    Application.CreateForm(TMergeForm, AppForm);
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
