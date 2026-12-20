program _537_NLP_HotlineDesk;

{
  NLP demo 537 - government hotline triage desk.  Lazarus/FPC port of the Delphi
  VCL project S:\NLP_Demo\_537_NLP_HotlineDesk.

  Thirty-two synthetic 12345 requests from eight places.  Each one is an id, a
  channel, a citizen's sentence and a place; the desk decides, with named rules
  only, who owns it and how fast it must be answered:

    * nine categories in a fixed precedence order - transport before education, so
      a complaint about a school bus goes to the transport bureau;
    * urgency from danger words: live wire, gas leak, fire, collapse, trapped
      person, poisoning and food safety are 1 day, outage and unpaid wages 3 days,
      everything else 7;
    * repeat detection by place + category + issue, so three nights of building
      noise from one estate become one dispatch, while a price complaint in the
      same food street stays separate.

  Every row carries the dispatch reason and a reply draft, so the operator sends a
  letter instead of forwarding a complaint.  The list, the metrics and the CSV all
  come from one pass, so the numbers on screen match the file.

  Command line:
    --selftest        triage everything, check, capture, exit
    --clicks          press every button, filter, pick a row, capture
    --resize          shrink to 980x620, capture (proves no column collapses)
    --shot=<file>     triage and capture to <file>
}
{$MODE DELPHI}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _537_HotlineCore,
  _537_HotlineForm,
  NLPDemo.Kit;

var
  AppForm: THotlineForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 537 HotlineDesk';

  EvidenceBegin;
  InstallCrashLog;
  try
    Application.CreateForm(THotlineForm, AppForm);
    AppForm.SetupDemo;
  except
    on E: Exception do
      begin
        EvidenceNote('EXCEPTION ' + E.ClassName + ': ' + E.Message +
          ' [stage=' + _537_HotlineCore.GStage + ']');
        SaveUtf8Text(ExeSideFile('error.log'),
          'EXCEPTION ' + E.ClassName + sLineBreak + E.Message + sLineBreak +
          'stage=' + _537_HotlineCore.GStage + sLineBreak);
        Application.Terminate;
      end;
  end;
  EvidenceFinish;
end.
