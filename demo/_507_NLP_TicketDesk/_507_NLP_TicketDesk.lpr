program _507_NLP_TicketDesk;

{
  NLP demo 507 - ticket extraction desk.  Lazarus/FPC port of the Delphi VCL
  project S:\NLP_Demo\_507_NLP_TicketDesk.

  The program opens the evidence log, installs the crash logger, streams the
  window from _507_TicketForm.lfm and hands control to the form.  All workflow
  lives in the form and in _507_TicketCore.

  Command line (same switches as the Delphi build):
    --selftest        generate, extract, scan the real inquiries, export; writes
                      selftest.txt / ticket.csv / preview.png / screen.png
    --clicks          press every button for real, write clicks.txt / clicks.png
    --shot=<file>     generate, extract, capture the window, exit
}

{$MODE DELPHI}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _507_TicketForm,
  NLPDemo.Kit;

var
  AppForm: TTicketForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 507 TicketDesk';

  EvidenceBegin;
  InstallCrashLog;
  Application.CreateForm(TTicketForm, AppForm);
  try
    AppForm.SetupDemo;
  except
    on E: Exception do
      begin
        EvidenceNote('EXCEPTION ' + E.ClassName + ': ' + E.Message);
        SaveUtf8Text(ExeSideFile('error.log'),
          'EXCEPTION ' + E.ClassName + sLineBreak + E.Message + sLineBreak);
        Halt(1);
      end;
  end;
  EvidenceFinish;
end.
