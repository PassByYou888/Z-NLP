program _536_NLP_ClaimsDesk;

{
  NLP demo 536 - claim completeness desk.  Lazarus/FPC port of the Delphi VCL
  project S:\NLP_Demo\_536_NLP_ClaimsDesk.

  Eight incoming claim packages, each described by what the handler actually has:
  a policy, an incident or diagnosis note, an invoice, an itemised cost sheet, an
  identity document and a bank card.  The desk marks the six slots, so "three of
  six" is a fact rather than an opinion, and it lists exactly what is still missing
  in the words the customer needs to hear.

  On top of completeness it checks consistency: a report filed before the incident,
  a receipt dated before the incident, a report more than thirty days late, and a
  claimed amount that the proofs do not support (more than ten percent apart is a
  conflict, five to ten percent is a watch item that keeps the package out of the
  automatic queue).  Packages with all six documents, no conflict and a tolerable
  gap are the ones the handler can pass without opening the file.

  Command line:
    --selftest        load, check, capture, exit
    --clicks          press every button, filter, pick a row, capture
    --resize          shrink to 980x620, capture (proves no column collapses)
    --shot=<file>     load and capture to <file>
}

{$MODE DELPHI}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _536_ClaimsCore,
  _536_ClaimsForm,
  NLPDemo.Kit;

var
  AppForm: TClaimsForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 536 ClaimsDesk';

  EvidenceBegin;
  InstallCrashLog;
  try
    Application.CreateForm(TClaimsForm, AppForm);
    AppForm.SetupDemo;
  except
    on E: Exception do
      begin
        EvidenceNote('EXCEPTION ' + E.ClassName + ': ' + E.Message +
          ' [stage=' + _536_ClaimsCore.GStage + ']');
        SaveUtf8Text(ExeSideFile('error.log'),
          'EXCEPTION ' + E.ClassName + sLineBreak + E.Message + sLineBreak +
          'stage=' + _536_ClaimsCore.GStage + sLineBreak);
        Application.Terminate;
      end;
  end;
  EvidenceFinish;
end.
