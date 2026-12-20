program _530_NLP_ResumeDesk;

{
  NLP demo 530 - resume matching desk.  Lazarus/FPC port of the Delphi VCL project
  S:\NLP_Demo\_530_NLP_ResumeDesk.

  One JD, twelve resumes.  Each candidate gets five numbers that add up to a
  hundred - semantic cosine 15, mandatory coverage 45, nice-to-have 10, years 20,
  degree 10 - plus a verdict at 78 / 65.  The desk exists to show the split, not
  just the total: the same 80 points can mean "cheap skills match" or "great fit
  who misses payment".

  Command line:
    --selftest        score everything, check, capture, exit
    --clicks          press every button, switch the must list, capture
    --resize          shrink to 980x620, capture (proves no column collapses)
    --shot=<file>     score and capture to <file>
}

{$MODE DELPHI}{$H+}{$codepage utf8}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _530_ResumeCore,
  _530_ResumeForm,
  NLPDemo.Kit;

var
  AppForm: TResumeForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 530 ResumeDesk';

  EvidenceBegin;
  InstallCrashLog;
  try
    Application.CreateForm(TResumeForm, AppForm);
    AppForm.SetupDemo;
  except
    on E: Exception do
      begin
        EvidenceNote('EXCEPTION ' + E.ClassName + ': ' + E.Message +
          ' [stage=' + _530_ResumeCore.GStage + ']');
        SaveUtf8Text(ExeSideFile('error.log'),
          'EXCEPTION ' + E.ClassName + sLineBreak + E.Message + sLineBreak +
          'stage=' + _530_ResumeCore.GStage + sLineBreak);
        Application.Terminate;
      end;
  end;
  EvidenceFinish;
end.
